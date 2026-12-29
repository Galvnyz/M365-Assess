const consumerMail = {
  "families": ["yahoo", "hotmail", "outlook", "live", "msn", "gmail", "googlemail", "ymail", "icloud", "aol", "proton", "protonmail", "gmx"],
  "domains": ["126.com", "163.com", "aim.com", "alice.it", "aol.com", "att.net", "bell.net", "bellsouth.net", "bigpond.com", "bigpond.net.au", "bk.ru", "bluewin.ch", "blueyonder.co.uk", "bol.com.br", "btinternet.com", "btopenworld.com", "centurylink.net", "charter.net", "comcast.net", "cox.net", "daum.net", "earthlink.net", "email.com", "fastmail.com", "fastmail.fm", "foxmail.com", "free.fr", "freenet.de", "frontier.com", "frontiernet.net", "gmail.com", "gmx.at", "gmx.ch", "gmx.co.uk", "gmx.com", "gmx.de", "gmx.fr", "gmx.net", "gmx.us", "googlemail.com", "hanmail.net", "hey.com", "home.nl", "hushmail.com", "icloud.com", "ig.com.br", "iinet.net.au", "inbox.ru", "interia.pl", "juno.com", "kpnmail.nl", "laposte.net", "libero.it", "list.ru", "live.ca", "live.co.uk", "live.com", "live.com.au", "live.com.mx", "live.de", "live.fr", "live.it", "live.nl", "mac.com", "mail.com", "mail.ru", "mailbox.org", "me.com", "msn.com", "naver.com", "netzero.net", "ntlworld.com", "o2.pl", "onet.pl", "optonline.net", "optusnet.com.au", "orange.fr", "outlook.com", "outlook.com.au", "outlook.com.br", "outlook.de", "outlook.es", "outlook.fr", "outlook.ie", "outlook.it", "outlook.jp", "planet.nl", "pm.me", "posteo.de", "proton.me", "protonmail.ch", "protonmail.com", "q.com", "qq.com", "rambler.ru", "rediffmail.com", "roadrunner.com", "rocketmail.com", "rogers.com", "rr.com", "sbcglobal.net", "seznam.cz", "sfr.fr", "shaw.ca", "sina.com", "sky.com", "skynet.be", "sohu.com", "spectrum.net", "sympatico.ca", "t-online.de", "talktalk.net", "telefonica.net", "telenet.be", "telus.net", "terra.com.br", "terra.es", "tin.it", "tiscali.it", "tuta.com", "tuta.io", "tutamail.com", "tutanota.com", "tutanota.de", "ukr.net", "uol.com.br", "usa.com", "verizon.net", "videotron.ca", "virgilio.it", "virginmedia.com", "wanadoo.fr", "web.de", "windstream.net", "wp.pl", "xfinity.com", "xtra.co.nz", "ya.ru", "yandex.com", "yandex.ru", "yeah.net", "ymail.com", "ziggo.nl", "zohomail.com"]
};
// The candidate reads a snapshot. Collected values, current decisions and local
// visibility/lane choices are distinct, even when a working copy is reopened.
const ReportModel = (() => {
  const statuses = ['Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed'];
  const statusLabels = {
    NotApplicable: 'Not applicable',
    NotLicensed: 'Not licensed',
    NotCollected: 'Not collected'
  };
  const statusLabel = status => Object.hasOwn(statusLabels, status) ? statusLabels[status] : status;
  // An Unknown check is one whose data could not be read, unless the collector
  // recorded how it obtained the data and still could not settle the answer.
  // Recorded statuses stay as they are: baselines, decisions and JSON use them.
  // Keep in step with Get-ResultStatusLabel in AssessmentDecisions.ps1.
  const outcome = row => row.status === 'Unknown' && !['Direct', 'Derived', 'Inferred'].includes(row.evidence?.collectionMethod) ? 'NotCollected' : row.status;
  const resultLabel = row => statusLabel(outcome(row));
  // Plain names for an assessor decision. A state other than Active explains why
  // the finding is back in the open queue, so it always travels with the type.
  const decisionTypes = {
    AcceptedRisk: 'Accepted risk',
    ManualAttestation: 'Attested'
  };
  const decisionStates = {
    Active: 'Active',
    Expired: 'Expired',
    EvidenceChanged: 'Evidence changed',
    Ambiguous: 'Matches several checks',
    Future: 'Not in effect yet',
    Ineligible: 'Does not apply',
    Unmatched: 'No matching check'
  };
  const named = (names, key) => Object.hasOwn(names, key) ? names[key] : String(key ?? '');
  const decisionNames = d => d ? [named(decisionTypes, d.type), d.daysLeft ? 'Expires soon' : named(decisionStates, d.state)] : [];
  const dayCount = days => days === 1 ? '1 day' : days + ' days';
  const decisionLabel = d => d?.state === 'Active' && !d.daysLeft ? decisionNames(d)[0] : decisionNames(d).join(' · ');
  // A risk accepted by result follows the status instead of the exact value. It must
  // be renewed yearly. Keep in step with AssessmentDecisions.ps1 (#1104).
  const decisionVersions = ['1.0', '1.1'];
  const renewalLimit = 366 * 86400000;
  const byResult = d => d?.type === 'AcceptedRisk' && d.match === 'SameResult';
  const decisionRule = d => byResult(d) ? 'The result is no worse than ' + d.observedStatus : 'The value stays exactly the same';
  const matchValid = d => d.match === undefined || d.match === null || d.match === 'ExactValue' || byResult(d) && ['Fail', 'Warning'].includes(d.observedStatus) && decisionTime(d.expiresAt) - decisionTime(d.approvedAt) <= renewalLimit;
  const riskHolds = (d, row) => byResult(d) ? row.status === 'Warning' || row.status === d.observedStatus : String(row.current ?? '') === d.observedValue;
  const unassessedOutcomes = ['NotCollected', 'Unknown', 'Skipped', 'NotLicensed', 'NotApplicable'];
  const lanes = ['now', 'soon', 'later'];
  // The sections a default run covers, in Invoke-M365Assessment's -Section order.
  const standardSections = {
    Tenant: 'Tenant',
    Identity: 'Identity',
    Licensing: 'Licensing',
    Email: 'Email',
    Intune: 'Intune',
    Security: 'Security',
    Collaboration: 'Collaboration (SharePoint, Teams, Forms)',
    PowerBI: 'Power BI',
    PowerPlatform: 'Power Platform',
    Hybrid: 'Hybrid'
  };
  const optInSections = {
    Inventory: 'Inventory',
    ActiveDirectory: 'Active Directory',
    SOC2: 'SOC 2',
    ValueOpportunity: 'Value Opportunity',
    Compromise: 'Compromise Indicators'
  };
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
    const outcomes = Object.fromEntries([...statuses, 'NotCollected'].map(s => [s, 0]));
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
      if (Object.hasOwn(counts, row.status)) {
        counts[row.status]++;
        outcomes[outcome(row)]++;
      } else other++;
      if (eligible(row.status) && row.actionable !== false && !row.otherFrameworksOnly) {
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
      outcomes: Object.freeze(outcomes),
      unavailable,
      unassessed: unavailable + counts.NotApplicable,
      observed: ratio(counts.Pass, scored),
      readiness: ratio(counts.Pass, scored + counts.Review),
      // A check the tenant has no license for is an unprotected area, so it lowers this
      // rate only. The observed rate is already adjusted to the licenses in place.
      withUnlicensed: ratio(counts.Pass, scored + counts.NotLicensed),
      open,
      lanes: Object.freeze(laneCounts)
    });
  }

  // "12 not collected", "3 skipped": why checks have no result, largest gap in evidence first.
  const unassessedReasons = (totals, keys = unassessedOutcomes) => keys.filter(key => totals.outcomes[key]).map(key => totals.outcomes[key] + ' ' + statusLabel(key).toLowerCase());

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
      if (!validTenant || !decisionVersions.includes(document.schemaVersion) || !matchValid(d) || !Number.isFinite(now) || !(until > from) || !/^[A-Z][A-Z0-9-]+$/.test(d.checkId) || typeof d.observedValue !== 'string' || ![d.setting, d.approvedBy, d.justification, d.evidence].every(nonblank)) return 'Ineligible';
      if (until <= now) return 'Expired';
      if (from > now) return 'Future';
      if (d.type === 'ManualAttestation') return row.status === 'Review' ? 'Active' : 'Ineligible';
      if (d.type !== 'AcceptedRisk') return 'Ineligible';
      if (!['Fail', 'Warning'].includes(row.status) || !riskHolds(d, row)) return 'EvidenceChanged';
      return 'Active';
    }
    // Mark an active decision that is about to lapse. Reports made before this
    // setting existed use the same 30 days that a run uses by default.
    const warningDays = data.reportExtras?.run?.decisionWarningDays ?? 30;
    return Object.freeze(decisions.map(d => {
      const result = {
        ...d,
        state: state(d)
      };
      const daysLeft = Math.ceil((decisionTime(d.expiresAt) - now) / 86400000);
      if (result.state === 'Active' && daysLeft <= warningDays) result.daysLeft = daysLeft;
      return Object.freeze(result);
    }));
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

  // Which sections ran, from the collectors recorded for the run. Separate from
  // completeness: a one-section run can collect everything it was asked for.
  function sectionScope(collectors) {
    const ran = new Set(collectors.map(c => c?.Section));
    const names = (labels, wanted) => Object.keys(labels).filter(id => ran.has(id) === wanted).map(id => labels[id]);
    const standard = names(standardSections, true),
      missing = names(standardSections, false);
    const assessed = [...standard, ...names(optInSections, true)];
    const total = standard.length + missing.length;
    const optional = names(optInSections, false);
    const label = !assessed.length || !missing.length ? '' : 'Partial assessment · ' + (assessed.length <= 3 ? assessed.join(', ') + ' only' : standard.length + ' of ' + total + ' standard sections');
    return Object.freeze({
      assessed,
      missing,
      optional,
      label,
      names: {
        ...standardSections,
        ...optInSections
      }
    });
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
    // Not licensed (and not applicable) checks are a tenant condition, not missing
    // collection (#1231). Only collector gaps and Unknown/Skipped checks make the
    // run Incomplete; the Collection tab still lists the not-licensed checks.
    const notCollected = totals.counts.Unknown + totals.counts.Skipped;
    let state = collection?.state === 'Complete' && collectors.length ? 'Complete' : 'Unspecified';
    if (collection?.state === 'Incomplete' || incompleteCollectors || missing || totals.other || notCollected) state = 'Incomplete';
    return Object.freeze({
      ...collection,
      collectors,
      sections: sectionScope(collectors),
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
    const instance = (kind, index) => {
      const ref = links.get(kind + ':' + index);
      return ref ? ref.sourceId + '-r' + ref.ordinal : 'g' + kind[0] + '-' + (index + 1);
    };
    const laneOf = (raw, id) => {
      const moved = Object.hasOwn(moves, id) ? moves[id] : moves[raw.checkId];
      return lanes.includes(moved) ? {
        lane: moved,
        moved
      } : {
        lane: lanes.includes(raw.lane) ? raw.lane : 'later'
      };
    };
    // A fix that is unsafe before another one follows it to a later lane, unless
    // someone moved the fix itself.
    const heldLane = (raw, id) => {
      const own = laneOf(raw, id);
      if (!raw.fixFirst || own.moved) return own.lane;
      return list(data.findings).reduce((lane, other, index) => {
        if (!eligible(other?.status) || String(other.checkId).replace(/\.\d+$/, '') !== raw.fixFirst.checkId) return lane;
        const first = laneOf(other, instance('findings', index)).lane;
        return lanes.indexOf(first) > lanes.indexOf(lane) ? first : lane;
      }, own.lane);
    };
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
        const instanceId = instance(kind, index);
        const decision = byScope(scope(raw))[0] || null;
        const actionable = !isIndicator && eligible(raw.status) && decision?.state !== 'Active';
        const effectiveLane = heldLane(raw, instanceId);
        const row = Object.freeze({
          ...raw,
          raw,
          outcome: outcome(raw),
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
      open: Object.freeze(findings.filter(row => row.actionable && !row.otherFrameworksOnly)),
      // Open checks that map only to frameworks the assessor did not choose (#1468).
      // They leave the Briefing and the plan, never the pass rates or the findings list.
      elsewhere: Object.freeze(findings.filter(row => row.actionable && row.otherFrameworksOnly)),
      applicable: Object.freeze(list(data.applicableFrameworks).map(id => list(data.frameworks).find(def => def?.id === id)?.full || id)),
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
    decisionTime,
    decisionNames,
    decisionLabel,
    dayCount,
    decisionVersions,
    byResult,
    decisionRule,
    matchValid,
    statusLabel,
    resultLabel,
    unassessedOutcomes,
    unassessedReasons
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
  explore: 'Findings',
  actions: 'Actions',
  'conditional-access': 'Conditional Access',
  sharepoint: 'SharePoint',
  inventory: 'Inventory',
  'value-opportunity': 'Value Opportunity',
  'secure-score': 'Secure Score',
  compliance: 'Compliance',
  changes: 'Changes',
  assessment: 'Details',
  guide: 'How to use this report'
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
  download: 'M12 3v12m-5-5 5 5 5-5M4 20h16',
  down: 'M5 9l7 7 7-7',
  person: 'M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0M4 21v-2a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v2',
  bolt: 'M13 2L4 14h7l-1 8 9-12h-7z',
  calendar: 'M4 6h16v15H4zM4 10h16M8 3v5M16 3v5',
  clock: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2',
  lock: 'M5 10h14v11H5zM8 10V7a4 4 0 0 1 8 0v3M12 14v3',
  building: 'M3 21h18M5 21V3h10v18M15 9h5v12M8.5 7h3M8.5 11h3M8.5 21v-6h3v6',
  checkCircle: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M7 12l3.5 3.5L17 9',
  ban: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M5 5l14 14',
  warning: 'M11 4q1-2 2 0l9 15q1 2-1 2H3q-2 0-1-2zM12 10v4m0 3v.2',
  verify: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9 9a3 3 0 1 1 4 3q-1 .4-1 2m0 3v.2',
  preview: 'M2 12Q12-3 22 12Q12 27 2 12M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  choice: 'M12 21v-5q0-4-4-6L4 6m0 5V6h5m3 10q0-4 4-6l4-4m-5 0h5v5',
  partial: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 2v20M12 7h8m-8 5h10m-10 5h8',
  groups: 'M13 8a3.5 3.5 0 1 1-7 0 3.5 3.5 0 0 1 7 0M2 20v-1q0-5 7.5-5t7.5 5v1M16 5a3 3 0 0 1 0 6m2 3q4 1 4 5v1',
  shield: 'M12 2 3.5 5v6q0 7 8.5 11 8.5-4 8.5-11V5zM8 12l3 3 5-6',
  browser: 'M3 4h18v16H3zM3 9h18M6 6.5h.1m3 0h.1',
  devices: 'M12 17H3V4h17v4M9 17v3m-3 0h6m3-9h7v10h-7z',
  sync: 'M3 10a9 9 0 0 1 16-4l2 3m0-6v6h-6m6 5a9 9 0 0 1-16 4l-2-3m0 6v-6h6',
  minus: 'M5 12h14',
  key: 'M12 15.5a4.5 4.5 0 1 1-9 0 4.5 4.5 0 0 1 9 0M10.7 12.3 20 3m-4 4 3 3',
  apps: 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM17 14v6m-3-3h6',
  mail: 'M3 5h18v14H3zM3 7l9 6 9-6',
  globe: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2q8 10 0 20-8-10 0-20',
  records: 'M9 4H5v17h14V4h-4M9 2.5h6v4H9zM8.5 11h7m-7 4h7',
  folder: 'M3 5h6l2 3h10v11H3z',
  chart: 'M4 3v17h17M8.5 16v-4m4.5 4V7m4.5 9v-6',
  document: 'M6 3h8l4 4v14H6zM14 3v5h4M9 13h6m-6 4h6',
  table: 'M3 4h18v16H3zM3 10h18M3 15h18M10 4v16',
  code: 'M8 7l-5 5 5 5m8-10 5 5-5 5M13.5 5l-3 14',
  save: 'M4 4h13l3 3v13H4zM8 4v5h7V4M8 20v-6h8v6',
  cloud: 'M7 19a5 5 0 0 1-.5-10 6 6 0 0 1 11.3 1.5A4.3 4.3 0 0 1 17.5 19z'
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

// A list shows one page at a time on screen, but paper has no Next button. Past this
// many rows an export is the better record, and laying them out would stall the browser.
const printRows = 1000;
// Rows that appear while a list completes itself for printing start out complete too.
let printStarted = false;
window.addEventListener('beforeprint', () => {
  printStarted = true;
}, true);
window.addEventListener('afterprint', () => {
  printStarted = false;
}, true);
function usePrinting() {
  const [printing, setPrinting] = useState(printStarted);
  useLayoutEffect(() => {
    // The browser takes its copy of the page as soon as beforeprint returns.
    const start = () => ReactDOM.flushSync(() => setPrinting(true));
    const end = () => setPrinting(false);
    // Capture, so that every list is complete before the page opens its closed sections.
    window.addEventListener('beforeprint', start, true);
    window.addEventListener('afterprint', end, true);
    return () => {
      window.removeEventListener('beforeprint', start, true);
      window.removeEventListener('afterprint', end, true);
    };
  }, []);
  return printing;
}
// The page and size to show: what the reader chose, or everything when printing. A size of 0 is All.
function usePrintPage(page, size) {
  return usePrinting() && size ? {
    page: 0,
    size: printRows
  } : {
    page,
    size
  };
}
function PrintLimit({
  total
}) {
  return usePrinting() && total > printRows ? /*#__PURE__*/React.createElement("p", {
    className: "print-limit"
  }, "This print has the first ", printRows.toLocaleString(), " of ", total.toLocaleString(), " rows. Export the list for the rest.") : null;
}

// Settings and menus stay closed on paper. Everything else a reader could open is opened.
const screenOnly = '.ex-config, .ex-filterbar *, .assess-columns, .inv-columns, .plan-visibility, .spo-saved, [open]';
function usePrintLayout(model) {
  useLayoutEffect(() => {
    let opened = [];
    const start = () => {
      opened = [...document.querySelectorAll('main details')].filter(el => !el.matches(screenOnly));
      for (const el of opened) el.open = true;
    };
    const end = () => {
      for (const el of opened) el.open = false;
      opened = [];
    };
    const style = document.createElement('style');
    style.dataset.transient = 'true';
    style.textContent = printMargins(model);
    document.head.append(style);
    window.addEventListener('beforeprint', start);
    window.addEventListener('afterprint', end);
    return () => {
      style.remove();
      window.removeEventListener('beforeprint', start);
      window.removeEventListener('afterprint', end);
    };
  }, [model]);
}

// Column headers stick to the top of the window while the page scrolls. A wrapper that scrolls
// sideways would trap its header, so only a table too wide for the page gets a scroll area of
// its own (data-wide). That header moves down by whatever part of the area is above the window.
function TableWrap({
  className,
  region,
  boxed,
  children,
  ...rest
}) {
  const own = useRef(null),
    ref = region || own;
  useLayoutEffect(() => {
    const wrap = ref.current,
      table = wrap.querySelector('table');
    const top = () => wrap.getBoundingClientRect().top;
    const lift = () => wrap.style.setProperty('--lift', wrap.hasAttribute('data-wide') ? Math.max(0, -top()) + 'px' : '0px');
    function measure() {
      // Borders only: clientWidth also drops the scroll bar, which would flip the answer back and forth.
      const wide = !!boxed || table.offsetWidth > wrap.offsetWidth - 2 * wrap.clientLeft + 1;
      if (wide !== wrap.hasAttribute('data-wide')) {
        // Resizing a column can add or remove the scroll area mid-table. Keep the same rows in view.
        const start = top(),
          above = wide ? -start : wrap.scrollTop;
        wrap.toggleAttribute('data-wide', wide);
        if (above > 0) {
          window.scrollBy(0, top() - (wide ? 0 : start - above));
          if (wide) wrap.scrollTop = above;
        }
      }
      lift();
    }
    measure();
    window.addEventListener('scroll', lift, {
      passive: true
    });
    const observer = window.ResizeObserver && new ResizeObserver(measure);
    observer?.observe(wrap);
    observer?.observe(table);
    return () => {
      window.removeEventListener('scroll', lift);
      observer?.disconnect();
    };
  }, [boxed]);
  return /*#__PURE__*/React.createElement("div", {
    ...rest,
    className: 'table-wrap' + (className ? ' ' + className : ''),
    ref: ref
  }, children);
}
const columnIds = ['status', 'finding', 'domain', 'controlId', 'checkId', 'sequence', 'severity', 'frameworks'];
const filterKeys = ['status', 'sequence', 'severity', 'framework', 'domain', 'profile', 'area', 'effort'];
const validStrings = values => Array.isArray(values) ? [...new Set(values.filter(v => typeof v === 'string' && v && v.length < 512))] : [];
// Inventory widths are kept per table: {users: {DisplayName: 240}}.
function inventoryWidths(saved) {
  const entries = value => value && typeof value === 'object' ? Object.entries(value) : [];
  return Object.fromEntries(entries(saved).filter(([id]) => /^[a-z]+$/.test(id)).map(([id, columns]) => [id, Object.fromEntries(entries(columns).filter(([key, px]) => /^\$?[A-Za-z]+$/.test(key) && Number.isFinite(px) && px >= 32 && px <= 2000))]));
}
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
    inventoryWidths: inventoryWidths(saved?.inventoryWidths),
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
  const savedMode = useRef(preferences.mode);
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
    // Sorting a table also lands here. Save the theme only once it is picked, so
    // the report's own default is not recorded as the viewer's choice.
    const picked = mode !== savedMode.current;
    savedMode.current = mode;
    const saved = [!picked || appearance.store('report-appearance', mode), appearance.store('report-density', density), appearance.store('report-scale', scale), !tenantId || appearance.store('report-table-' + tenantId, JSON.stringify(tableSettings(preferences)))];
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
  drawer = false,
  wide = false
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
    className: 'shell-dialog' + (drawer ? ' drawer' : '') + (wide ? ' wide' : ''),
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
  const printing = usePrinting();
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
  }, !board && timing.length > 0 && /*#__PURE__*/React.createElement("b", null, timing.join(' / ')), single ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", null, single.actionable ? ReportPlan.action(single) : ReportModel.resultLabel(single)), /*#__PURE__*/React.createElement("b", {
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
  }, " for ", group.label))), (expanded || printing) && /*#__PURE__*/React.createElement("div", {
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
    }), /*#__PURE__*/React.createElement("strong", null, row.checkId), /*#__PURE__*/React.createElement("span", null, [ReportModel.resultLabel(row), !single && row.severity, !single && row.effort && row.effort + ' effort'].filter(Boolean).join(' · '))), !single && /*#__PURE__*/React.createElement("strong", null, row.setting), row.actionable && /*#__PURE__*/React.createElement("p", null, row.remediation || 'Review this check against the recommended configuration.'), row.recommended && /*#__PURE__*/React.createElement("p", null, "Recommended · ", row.recommended), plan[id]?.ticket && /*#__PURE__*/React.createElement("p", null, "Ticket · ", plan[id].ticket), /*#__PURE__*/React.createElement("div", {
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
    'briefing-exposures': 'Exposures',
    'briefing-actions': 'Where to start',
    'briefing-stats': 'Assessment overview',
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
    className: "card plan-visibility"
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
  const pool = mode === 'open' ? model.open : mode === 'elsewhere' ? model.elsewhere : model.findings;
  const available = pool.filter(row => (mode === 'hidden' ? row.hidden : !row.hidden) && (!scoped || scoped.has(row.instanceId)) && (!team || ReportPlan.team(row) === team) && [row.checkId, row.setting, row.domain, plan[row.instanceId]?.owner, plan[row.instanceId]?.ticket].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
  const board = layout === 'board' && mode === 'open';
  const expiring = model.decisions.filter(d => d.daysLeft).length;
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
  const printing = usePrinting();
  function groups(list, column) {
    const all = ReportBriefing.groups(list);
    const last = Math.max(0, Math.ceil(all.length / 30) - 1);
    const start = column || printing ? 0 : Math.min(last, page) * 30;
    const limit = printing ? printRows : column ? route.limits?.[column] || 6 : 30;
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
    }, "Show ", Math.min(25, all.length - limit), " more ", all.length - limit === 1 ? 'group' : 'groups', " in ", ReportPlan.sequence[column], " (", all.length - limit, " remaining) ", /*#__PURE__*/React.createElement(ShellIcon, {
      name: "down",
      size: 15
    })), !column && last > 0 && /*#__PURE__*/React.createElement("div", {
      className: "flex plan-pager"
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
  // A run with only saved decisions has no Findings page to sit under.
  const nested = props.sections.pages.explore;
  const Heading = nested ? 'h2' : 'h1';
  return /*#__PURE__*/React.createElement("section", {
    className: "work-plan"
  }, nested && /*#__PURE__*/React.createElement("div", {
    className: "ex-page"
  }, /*#__PURE__*/React.createElement(FindingsTitle, null), /*#__PURE__*/React.createElement(FindingsTabs, {
    section: "actions",
    choose: section => section !== 'actions' && navigate('explore', {
      section
    })
  })), /*#__PURE__*/React.createElement("div", {
    className: "plan-heading"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement(Heading, null, "Remediation plan"), /*#__PURE__*/React.createElement(SpoEntry, {
    model: props.model,
    navigate: props.navigate
  }), /*#__PURE__*/React.createElement(SpoSavedWork, props), /*#__PURE__*/React.createElement("p", null, "Open checks include failures, warnings and manual reviews. Assign owners and save a working copy to keep changes.")), /*#__PURE__*/React.createElement("div", {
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
  }, "Decisions (", model.decisions.length, ")", expiring > 0 && ' · ' + expiring + (expiring === 1 ? ' expires soon' : ' expire soon')))), mode === 'decisions' ? /*#__PURE__*/React.createElement(PlanDecisions, props) : /*#__PURE__*/React.createElement(React.Fragment, null, scoped && route.title && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("strong", null, "Priority · ", route.title), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      setSelected(new Set());
      navigate('actions', {}, true);
    }
  }, "Show full plan")), /*#__PURE__*/React.createElement("div", {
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
  }, "Hidden findings"), model.elsewhere.length > 0 && /*#__PURE__*/React.createElement("option", {
    value: "elsewhere"
  }, "Other frameworks (", model.elsewhere.length, ")")), /*#__PURE__*/React.createElement("select", {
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
  }, "Reset filters")), mode === 'elsewhere' && /*#__PURE__*/React.createElement("p", null, "These open checks map only to frameworks that were not chosen for this assessment, so they are not in the plan. It covers ", briefNames(model.applicable), ". Critical checks and open Defender alerts always stay in the plan."), !board && mode === 'open' && /*#__PURE__*/React.createElement("div", {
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
  }, briefCheckCount(rows.length), mode === 'open' && ' open', board && ' · Related checks share a card', chosen.length > 0 && /*#__PURE__*/React.createElement("strong", null, " · ", chosen.length, " selected")), /*#__PURE__*/React.createElement("button", {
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
    onClick: () => ReportDelivery.save(ReportDelivery.fileName(model, 'Selected-Tasks', '.csv'), ReportDelivery.actionCsv(rows, plan), 'text/csv;charset=utf-8')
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
    if (['31b-SharePoint-Review.csv', '31c-SharePoint-Changes.csv'].includes(src.fileName) && file.size > 32 * 1024 * 1024) throw Error('SharePoint table exceeds 32 MiB. Repeat with fewer sites or libraries.');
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
  // Raw service errors are unreadable at a glance. Say what happened in plain words
  // and let the caller keep the original as technical detail.
  function reason(error) {
    const detail = String(error || '').trim();
    const technical = detail.length > 180 || /[\r\n]|request-id|GraphCollectionIncomplete|https?:\/\/|HTTP[ /]|[0-9a-f]{8}-[0-9a-f]{4}-/i.test(detail);
    return {
      technical,
      text: !technical ? detail : /\b403\b|access denied|forbidden|insufficient privileges/i.test(detail) ? 'Access was denied. Check the account’s permissions for this service.' : /\b404\b|Request_ResourceNotFound/i.test(detail) ? 'Some requested records could not be found or read. Verify the affected resources and access.' : /timed? out|timeout|\b429\b|throttl/i.test(detail) ? 'Requests timed out or were rate limited. Retry this collector before relying on its results.' : 'Collection was incomplete. Review the technical details before relying on these results.'
    };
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
    reason,
    explore
  };
})();
function AssessmentFields({
  values,
  labels = {},
  className = 'assess-fields',
  format = ReportAssessment.text
}) {
  const pairs = Object.entries(values || {}).filter(([, value]) => ReportAssessment.defined(value));
  if (!pairs.length) return /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No data recorded in this report.");
  return /*#__PURE__*/React.createElement("dl", {
    className: className
  }, pairs.map(([field, value]) => /*#__PURE__*/React.createElement("div", {
    key: field
  }, /*#__PURE__*/React.createElement("dt", null, Object.hasOwn(labels, field) ? labels[field] : ReportAssessment.label(field)), /*#__PURE__*/React.createElement("dd", null, format(value)))));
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
function CollectorMessage({
  collector
}) {
  const detail = String(collector.Error || '').trim();
  if (!detail) return /*#__PURE__*/React.createElement("p", null, "Review source availability and permissions before drawing conclusions from this collector.");
  const {
    text: summary,
    technical
  } = ReportAssessment.reason(detail);
  if (!technical) return /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, detail);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, summary), /*#__PURE__*/React.createElement("details", {
    className: "collector-diagnostic"
  }, /*#__PURE__*/React.createElement("summary", null, "Technical details"), /*#__PURE__*/React.createElement("pre", null, detail)));
}
function AssessmentCollection({
  model,
  navigate,
  route,
  copyText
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
  const shown = usePrintPage(page, size);
  const unavailable = model.findings.filter(row => ['Unknown', 'Skipped', 'NotLicensed'].includes(row.status));
  const reasons = ReportModel.unassessedReasons(model.totals, ['NotCollected', 'Unknown', 'Skipped', 'NotLicensed']);
  function exportStatus() {
    const columns = ['Section', 'Collector', 'Status', 'Items', 'Error', 'File', 'Availability', 'Linked observations'];
    ReportAssessment.download(ReportAssessment.csv(columns, rows.map(({
      c,
      file,
      rows
    }) => [c.Section, c.Collector, c.Status, c.Items, c.Error, file?.fileName, file?.state, file ? rows.length : ''])), 'Collection-status.csv');
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(CoverageTable, {
    model,
    navigate
  }, unavailable.length > 0 && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, ReportAssessment.count(unavailable.length, 'unavailable check')), " · ", reasons.join(' · ')), model.totals.counts.NotApplicable > 0 && /*#__PURE__*/React.createElement("p", null, model.totals.counts.NotApplicable, " not applicable · ", model.totals.unassessed, " unassessed in total"), model.totals.unassessed > 0 && /*#__PURE__*/React.createElement("p", null, "Both rates exclude unassessed checks. Licensing and applicability are separate from missing data."), collection.scope && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Collection scope"), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, collection.scope)), [...new Set(model.warnings)].map(text => /*#__PURE__*/React.createElement("p", {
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
  }, "Review permissions"))), /*#__PURE__*/React.createElement(SetupSteps, {
    model,
    navigate,
    copyText,
    rows: model.findings,
    open: true
  }), list.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Every data source"), /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Find a data source",
    value: query,
    placeholder: "Find a data source or service",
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
  }, rows.length, " of ", list.length, " data sources · Incomplete results first"), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, rows.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map(({
    c,
    file,
    rows,
    i,
    incomplete
  }) => /*#__PURE__*/React.createElement("details", {
    key: i
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, c.Collector || 'Unnamed collector', /*#__PURE__*/React.createElement("small", null, c.Section, " · ", ReportAssessment.count(c.Items ?? 'Unknown', 'record'))), /*#__PURE__*/React.createElement("span", {
    className: "assess-status",
    "data-gap": incomplete
  }, c.Status || 'Unspecified')), incomplete && /*#__PURE__*/React.createElement(CollectorMessage, {
    collector: c
  }), file ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(AssessmentFields, {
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
  }, "No matching data sources.")), /*#__PURE__*/React.createElement(AssessmentPager, {
    length: rows.length,
    page,
    size,
    onPage: page => update({
      page
    })
  })));
}

// Collectors store nested snapshots (such as Conditional Access PolicyDetails)
// as compact JSON. Indent them for reading; Copy record keeps the original text.
function AssessmentValue({
  value
}) {
  const json = React.useMemo(() => {
    if (typeof value !== 'string' || !/^\s*[[{]/.test(value)) return null;
    try {
      return JSON.stringify(JSON.parse(value), null, 2);
    } catch {
      return null;
    }
  }, [value]);
  return json ? /*#__PURE__*/React.createElement("pre", {
    className: "assess-json"
  }, json) : value;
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
  }, "Empty") : /*#__PURE__*/React.createElement(AssessmentValue, {
    value: value
  }))))) : /*#__PURE__*/React.createElement("p", null, "The source reference is recorded. Open the verified table to review the original fields."));
}
const sourceBatch = 500;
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
  // One CSV is shown at a time, so every matching record is listed in a single scroll area.
  // Rows mount in batches as the reader scrolls so very large sources stay responsive.
  const [mounted, setMounted] = React.useState(sourceBatch);
  React.useEffect(() => setMounted(sourceBatch), [results]);
  const target = ordinal ? results.findIndex(r => r.ordinal === ordinal) : -1;
  const printing = usePrinting();
  const count = Math.min(results.length, Math.max(mounted, target + 1, printing ? printRows : 0));
  const more = () => setMounted(Math.min(results.length, count + sourceBatch));
  const region = React.useRef(null),
    sentinel = React.useRef(null);
  React.useEffect(() => {
    const node = sentinel.current;
    if (!node || typeof IntersectionObserver !== 'function') return;
    const observer = new IntersectionObserver(entries => entries.some(e => e.isIntersecting) && more(), {
      root: region.current,
      rootMargin: '600px 0px'
    });
    observer.observe(node);
    return () => observer.disconnect();
  });
  function update(patch) {
    navigate('assessment', {
      ...route,
      sourceId,
      page: undefined,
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
    dismiss: () => update({})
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
      hidden: all.filter(k => k === i ? shown.includes(k) : !shown.includes(k))
    })
  }), i + 1, " · ", name)))), /*#__PURE__*/React.createElement("p", {
    className: "muted",
    "aria-live": "polite"
  }, results.length, " of ", rows.length, " records · Export includes every column across all matching records."), /*#__PURE__*/React.createElement(TableWrap, {
    boxed: true,
    className: "assess-table assess-source",
    role: "region",
    "aria-label": "Source table",
    tabIndex: 0,
    region: region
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
  }, headers[i] || 'Column ' + (i + 1), " ", sort === i ? descending ? '↓' : '↑' : '↕'))))), /*#__PURE__*/React.createElement("tbody", null, results.slice(0, count).map(({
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
      ordinal: n
    })
  }, "#", n)), shown.map(i => /*#__PURE__*/React.createElement("td", {
    key: i
  }, cells[i]?.length > 120 ? cells[i].slice(0, 120) + '…' : cells[i])))))), count < results.length && /*#__PURE__*/React.createElement("button", {
    className: "shell-link assess-more",
    ref: sentinel,
    onClick: more
  }, "Showing ", count, " of ", results.length, " · Load more records")), /*#__PURE__*/React.createElement(PrintLimit, {
    total: results.length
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
function AssessmentDecisions({
  model,
  navigate,
  openFinding,
  sections
}) {
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decisions (", model.decisions.length, ")"), sections?.pages.actions && /*#__PURE__*/React.createElement("button", {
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
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, d.setting, /*#__PURE__*/React.createElement("small", null, d.checkId, " · ", ReportModel.decisionNames(d)[0])), /*#__PURE__*/React.createElement("span", null, ReportModel.decisionNames(d)[1])), /*#__PURE__*/React.createElement(AssessmentFields, {
      values: {
        approvedBy: d.approvedBy,
        approvedAt: d.approvedAt,
        expiresAt: d.expiresAt,
        justification: d.justification,
        evidence: d.evidence,
        observedValue: d.observedValue,
        ...(d.type === 'AcceptedRisk' ? {
          acceptedWhile: ReportModel.decisionRule(d)
        } : {})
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
  const tenant = {
    tenant: ['Tenant overview', AssessmentTenant],
    collection: ['Collection', AssessmentCollection]
  };
  const views = props.model.data.redacted ? tenant : {
    ...tenant,
    sources: ['Source tables', AssessmentSources],
    permissions: ['Permissions', AssessmentPermissions],
    decisions: ['Decisions', AssessmentDecisions],
    run: ['Run details', AssessmentRun]
  };
  const tab = Object.hasOwn(views, props.route.tab) ? props.route.tab : 'tenant';
  const View = views[tab][1];
  return /*#__PURE__*/React.createElement("section", {
    className: "assess",
    "aria-label": "Assessment details"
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

// Assessment details · Permissions. Reads _PermissionDeficits.json: Graph
// permissions, the app's Entra read roles (app-only), service sign-ins and
// tenant-side requirements the tool cannot verify. Older files carry only the
// Graph keys; the extra groups are then left out.
const AccessLabels = {
  service: {
    Graph: 'Microsoft Graph',
    ExchangeOnline: 'Exchange Online',
    Purview: 'Purview (Security & Compliance)',
    Teams: 'Microsoft Teams'
  },
  signIn: {
    Connected: 'Signed in',
    Failed: 'Sign-in failed',
    NotInstalled: 'Module not installed',
    NotLicensed: 'Not licensed',
    NotAttempted: 'Not attempted'
  },
  role: assigned => assigned === true ? 'Assigned' : assigned === false ? 'Missing' : 'Not verified'
};
function AccessGroup({
  title,
  rows
}) {
  if (!rows.length) return null;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h3", {
    className: "assess-access-group"
  }, title), rows.map(([key, name, state]) => /*#__PURE__*/React.createElement("div", {
    className: "assess-line",
    key: key
  }, /*#__PURE__*/React.createElement("span", null, name), /*#__PURE__*/React.createElement("span", null, state))));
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
  const unknown = values(p.unverified);
  const grants = values(p.servicePermissions);
  const grantName = g => g.resource + ' / ' + g.permission;
  const sections = [...new Set([...values(p.activeSections), ...Object.keys(p.sections || {})])];
  const granted = values(p.granted).map(v => v.toLowerCase());
  const directory = p.directoryRoles;
  const roles = values(directory?.roles);
  const rolesUnknown = roles.filter(r => r.assigned == null).map(r => r.name);
  const rolesMissing = roles.filter(r => r.assigned === false).map(r => r.name);
  const services = values(p.services);
  const serviceName = name => AccessLabels.service[name] || name;
  const unavailable = services.filter(s => s.commands?.status === 'Missing');
  const unresolved = [...unknown, ...rolesUnknown, ...grants.filter(g => g.status === 'Unverified').map(grantName), ...services.filter(s => s.commands?.status === 'Unverified').map(s => serviceName(s.name) + ' commands')];
  const missingGrants = grants.filter(g => g.status === 'Missing').map(grantName);
  const failed = services.filter(s => s.status === 'Failed').map(s => serviceName(s.name));
  const rolesText = !directory ? null : roles.length ? roles.map(r => r.name + ' · ' + AccessLabels.role(r.assigned).toLowerCase()).join(', ') : directory.note || (directory.checked ? 'None required by the selected sections' : 'Not checked');
  const signInText = services.length ? services.map(s => serviceName(s.name) + ' · ' + (AccessLabels.signIn[s.status] || s.status).toLowerCase()).join(', ') : null;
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
      missing: summary(p.missing),
      roles: rolesText,
      signIns: signInText
    },
    labels: {
      required: 'Graph permissions required',
      granted: 'Graph permissions granted',
      missing: 'Graph permissions missing',
      roles: 'Entra roles',
      signIns: 'Service sign-ins'
    }
  }), p.authMode === 'AppOnly' && !directory && p.servicePermissions == null && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "This run recorded Microsoft Graph permissions only. Check the setup log for Exchange, Purview and directory role warnings."), missingGrants.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Missing application permissions · ", missingGrants.join(', ')), unresolved.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Could not verify · ", unresolved.join(', '), ". Check the setup log before changing access."), unavailable.map(s => /*#__PURE__*/React.createElement("p", {
    key: s.name,
    className: "shell-warning"
  }, serviceName(s.name), " commands unavailable · ", values(s.commands.missing).join(', '))), missing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Missing Graph permissions · ", missing.join(', ')), rolesMissing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Missing Entra roles · ", rolesMissing.join(', ')), failed.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Sign-in failed · ", failed.join(', ')), directory?.checked && roles.length > 0 && directory.note && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, directory.note), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Sign-in and command availability are separate checks. Review collection results to see what returned data.")), /*#__PURE__*/React.createElement("h2", null, "Access by section"), /*#__PURE__*/React.createElement("div", {
    className: "card assess-list"
  }, sections.map(section => {
    const scope = p.sections?.[section];
    const gap = values(scope?.missing);
    const required = values(scope?.required);
    const sectionRoles = roles.filter(r => values(r.sections).includes(section));
    const roleGap = values(scope?.roles?.missing);
    const sectionServices = values(scope?.services);
    const prerequisites = values(scope?.prerequisites);
    const sectionGrants = values(scope?.servicePermissions);
    const commandChecks = sectionServices.filter(s => s.commands);
    const graphUnknown = values(scope?.unverified);
    const deficit = gap.length || roleGap.length || sectionGrants.some(g => g.status === 'Missing') || sectionServices.some(s => ['Failed', 'NotInstalled'].includes(s.status) || s.commands?.status === 'Missing');
    const unverified = graphUnknown.length || sectionRoles.some(r => r.assigned == null) || sectionGrants.some(g => g.status === 'Unverified') || sectionServices.some(s => s.status === 'NotAttempted' || s.commands?.status === 'Unverified');
    const state = deficit ? 'Deficit' : unverified || scope?.ok === false ? 'Unverified' : prerequisites.length ? 'Manual review' : scope?.ok === true ? 'No reported deficit' : 'Unknown';
    return /*#__PURE__*/React.createElement("details", {
      key: section
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", null, section), /*#__PURE__*/React.createElement("span", null, state)), /*#__PURE__*/React.createElement("p", null, scope?.required == null ? 'Unknown Graph permissions' : ReportAssessment.count(required.length, 'Graph permission'), " required · ", summary(scope?.missing), " missing", sectionRoles.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", ReportAssessment.count(sectionRoles.length, 'Entra role'), " required · ", roleGap.length, " missing")), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Graph permissions",
      rows: [...new Set([...required, ...gap])].map(name => [name, /*#__PURE__*/React.createElement("code", null, name), gap.includes(name) ? 'Missing' : graphUnknown.includes(name) ? 'Unverified' : granted.includes(name.toLowerCase()) ? 'Granted' : 'Unconfirmed'])
    }), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Exchange and Purview application permissions",
      rows: sectionGrants.map(g => [g.service, grantName(g), g.status])
    }), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Entra roles",
      rows: sectionRoles.map(r => [r.name, r.name, roleGap.includes(r.name) ? 'Missing' : AccessLabels.role(r.assigned)])
    }), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Service sign-ins",
      rows: sectionServices.map(s => [s.name, serviceName(s.name), AccessLabels.signIn[s.status] || s.status])
    }), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Workload commands",
      rows: commandChecks.map(s => [s.name, serviceName(s.name), s.commands.status === 'Missing' ? 'Unavailable · ' + values(s.commands.missing).join(', ') : s.commands.status])
    }), /*#__PURE__*/React.createElement(AccessGroup, {
      title: "Other requirements",
      rows: prerequisites.map(text => [text, text, 'Not verified by the tool'])
    }));
  }), !sections.length && /*#__PURE__*/React.createElement("p", null, "No section details were recorded."), ['required', 'granted', 'missing', 'unverified'].map(k => p[k] != null && /*#__PURE__*/React.createElement("details", {
    key: k
  }, /*#__PURE__*/React.createElement("summary", null, "All ", k, " Graph permissions (", summary(p[k]), ")"), values(p[k]).map(name => /*#__PURE__*/React.createElement("p", {
    key: name
  }, /*#__PURE__*/React.createElement("code", null, name)))))));
}
const inventorySizes = [12, 25, 50, 100];

// cell can return an element for one value. Search still uses the text.
function TenantInventory({
  title,
  rows,
  columns,
  note,
  cell,
  open
}) {
  const [query, setQuery] = React.useState('');
  const [page, setPage] = React.useState(0);
  const [size, setSize] = React.useState(inventorySizes[0]);
  const keys = Object.keys(columns);
  const results = rows.filter(row => keys.some(k => ReportAssessment.text(row[k]).toLowerCase().includes(query.toLowerCase())));
  const at = usePrintPage(page, size);
  const shown = at.size ? results.slice(at.page * at.size, (at.page + 1) * at.size) : results;
  return /*#__PURE__*/React.createElement("details", {
    className: "card assess-inventory",
    open: open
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
  }, results.length, " matching ", results.length === 1 ? 'record' : 'records'), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table",
    tabIndex: 0,
    role: "region",
    "aria-label": title
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, Object.entries(columns).map(([key, value]) => /*#__PURE__*/React.createElement("th", {
    scope: "col",
    key: key
  }, value)))), /*#__PURE__*/React.createElement("tbody", null, shown.map((row, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, keys.map(key => /*#__PURE__*/React.createElement("td", {
    key: key
  }, cell?.(row, key) ?? (ReportAssessment.text(row[key]) || '—')))))))), /*#__PURE__*/React.createElement(PrintLimit, {
    total: results.length
  }), /*#__PURE__*/React.createElement(AssessmentPager, {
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
function TenantCard({
  title,
  icon,
  source,
  children,
  note
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "card tenant-card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex tenant-heading"
  }, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: icon,
    size: 21
  }), title), source), children, note && /*#__PURE__*/React.createElement("p", {
    className: "tenant-note"
  }, note));
}
function tenantCount(value) {
  return /^\d+$/.test(value) && Number.isSafeInteger(Number(value)) ? Number(value).toLocaleString() : ReportAssessment.text(value);
}
function TenantRates({
  rates,
  labels
}) {
  const rows = Object.entries(rates || {});
  if (!rows.length) return /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "No data recorded in this report.");
  return /*#__PURE__*/React.createElement("dl", {
    className: "tenant-rates"
  }, rows.map(([key, rate]) => {
    const {
      yes,
      known,
      unknown
    } = rate || {};
    const percent = known > 0 && ReportAssessment.defined(yes) ? 100 * yes / known : null;
    return /*#__PURE__*/React.createElement("div", {
      key: key
    }, /*#__PURE__*/React.createElement("dt", null, Object.hasOwn(labels, key) ? labels[key] : ReportAssessment.label(key)), /*#__PURE__*/React.createElement("dd", null, Number.isFinite(percent) ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", {
      className: "tenant-track",
      "aria-hidden": "true"
    }, /*#__PURE__*/React.createElement("span", {
      style: {
        width: percent + '%'
      }
    })), /*#__PURE__*/React.createElement("strong", null, percent > 0 && percent < 1 ? '<1' : percent > 99 && percent < 100 ? '>99' : Math.round(percent), "%"), /*#__PURE__*/React.createElement("span", {
      className: "tenant-base"
    }, tenantCount(yes), " of ", tenantCount(known))) : /*#__PURE__*/React.createElement("span", {
      className: "tenant-unavailable"
    }, "Unavailable"), unknown > 0 && /*#__PURE__*/React.createElement("small", null, tenantCount(unknown), " unknown")));
  }));
}
function AssessmentTenant({
  model,
  navigate,
  overrides,
  sections
}) {
  // Lists whose records the Inventory page already shows are left out here. A Lightweight
  // report keeps them until the original file is attached, as Inventory has no rows before that.
  const inventoryTabs = {
    licenses: 'licenses',
    'privileged-roles': 'roles'
  };
  const inInventory = key => sections?.inventory.some(({
    set,
    src
  }) => set.id === inventoryTabs[key] && !!ReportAssessment.tableFor(model, src).rows);
  const show = key => !overrides?.hiddenElements?.includes('appendix-' + key) && !inInventory(key);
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
  // No rows are not a clean result. Older reports list no source files, so they keep their numbers (#1404).
  const adSource = sources(model).find(src => src.fileName === '26-AD-Security.csv');
  const adRead = !hybrid?.entraOnly && (!sources(model).length || ['Complete', 'Partial'].includes(adSource?.status));
  const adItems = ReportSecureScore.read(model)?.find(area => area.id === 'Active Directory');
  const dns = list(data.dns);
  const categories = new Map();
  const intune = [[/^COMPLIANCE/, 'Device compliance'], [/^DEVICE/, 'Device configuration'], [/^CONFIG/, 'Configuration profiles'], [/^APP/, 'App protection'], [/^SECURITY/, 'Security baselines'], [/^(VPN|WIFI|REMOTE)/, 'VPN and network'], [/^REMOVABLEMEDIA/, 'Removable media'], [/^(ENROLLMENT|ENROLL|INVENTORY|AUTODISC)/, 'Enrollment'], [/^(ENCRYPTION|MOBILEENCRYPT|FIPS)/, 'Encryption'], [/^(RBAC|MAA|WIPEAUDIT|UPDATE|MOBILECODE|PORTSTORAGE)/, 'Administration and updates']];
  for (const row of model.findings.filter(row => row.domain === 'Intune')) {
    const id = String(row.checkId).replace(/^INTUNE-/, '');
    const name = intune.find(([pattern]) => pattern.test(id))?.[1] || 'Other';
    if (!categories.has(name)) categories.set(name, []);
    categories.get(name).push(row);
  }
  function link(fileName, compact = false) {
    const src = sources(model).find(s => s.fileName === fileName && s.state !== 'Blocked');
    const label = 'View source · ' + fileName;
    return src && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      title: compact ? fileName : undefined,
      "aria-label": label,
      onClick: () => navigate('assessment', {
        tab: 'sources',
        sourceId: src.sourceId
      })
    }, compact ? 'View source' : label, compact && /*#__PURE__*/React.createElement(ShellIcon, {
      name: "forward",
      size: 15
    }));
  }
  const facts = (title, values, file, labels, note) => /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, title), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: values,
    labels: labels
  }), note && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, note), file && link(file));
  const securityDefaults = extras?.securityDefaultsEnabled ?? directory?.SecurityDefaultsEnabled ?? (defaults.length === 1 ? defaults[0].current : null);
  const defaultsLabel = /^true$/i.test(securityDefaults) ? 'Enabled' : /^false$/i.test(securityDefaults) ? 'Disabled' : securityDefaults;
  const users = {
    ...data.users?.[0],
    ...extras?.users
  };
  const strengthLabels = {
    phishResistant: 'Phishing-resistant',
    standard: 'Standard',
    weak: 'Weak',
    none: 'None or unrecorded'
  };
  const strength = {};
  if (mfa?.total > 0) {
    for (const key of Object.keys(strengthLabels)) {
      if (defined(mfa[key])) strength[key] = {
        yes: mfa[key],
        known: mfa.total
      };
    }
  }
  const dnsNote = dns.length ? [dns.filter(r => r.SPF && !r.SPF.includes('Not')).length + ' SPF records', dns.filter(r => r.DKIMStatus === 'OK').length + ' DKIM OK', dns.filter(r => ['reject', 'quarantine'].includes(r.DMARCPolicy)).length + ' enforcing DMARC'].join(' · ') : '';
  const strengthCard = /*#__PURE__*/React.createElement(TenantCard, {
    title: "MFA strength",
    icon: "shield",
    source: link('03-MFA-Report.csv', true),
    note: mfa?.total > 0 && (mfa.excluded > 0 ? `Only MFA-capable users count as having MFA. ${tenantCount(mfa.excluded)} accounts that cannot do MFA are left out (${mfa.excludedReasons}).` : 'Only MFA-capable users count as having MFA: a method the authentication methods policy blocks counts as none.')
  }, /*#__PURE__*/React.createElement(TenantRates, {
    rates: strength,
    labels: strengthLabels
  }), mfa?.total > 0 && /*#__PURE__*/React.createElement(AssessmentFields, {
    className: "tenant-admins",
    format: tenantCount,
    values: {
      'Accounts in MFA scope': mfa.total,
      Administrators: mfa.admins,
      'Admins without MFA': mfa.adminsWithoutMfa,
      'Registered but not MFA capable': mfa.registeredNotCapable,
      'Excluded (cannot do MFA)': mfa.excluded
    }
  }));
  const intuneCoverage = /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Intune coverage by category"), !categories.size ? /*#__PURE__*/React.createElement("p", {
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
  if (data.redacted) return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Directory, account, license, role, mail, SharePoint and device records are left out of this copy."), mfa?.total > 0 && strengthCard, intuneCoverage);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "tenant-pair"
  }, show('tenant') && /*#__PURE__*/React.createElement(TenantCard, {
    title: "Directory",
    icon: "building",
    source: link('01-Tenant-Info.csv', true)
  }, /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      ...directory,
      SecurityDefaultsEnabled: defaultsLabel
    },
    labels: {
      OrgDisplayName: 'Organization',
      TenantId: 'Tenant ID',
      DefaultDomain: 'Default domain',
      CreatedDateTime: 'Created',
      tenantAgeYears: 'Tenant age (years)',
      SecurityDefaultsEnabled: 'Security Defaults'
    }
  })), /*#__PURE__*/React.createElement(TenantCard, {
    title: "Accounts",
    icon: "groups",
    source: link('02-User-Summary.csv', true),
    note: /*#__PURE__*/React.createElement(React.Fragment, null, defined(users.StaleMember) && 'Stale members are enabled non-guests who haven’t signed in for 90 days or have never signed in. ', sections?.inventory.some(({
      set
    }) => set.id === 'users') && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => navigate('inventory', {
        tab: 'users'
      })
    }, "Review accounts in Inventory →"))
  }, /*#__PURE__*/React.createElement(AssessmentFields, {
    className: "tenant-counts",
    format: tenantCount,
    values: {
      'Total users': users.TotalUsers,
      Licensed: users.Licensed,
      'Guest users': users.GuestUsers,
      'Cloud only': users.CloudOnly,
      'On-premises sync': users.SyncedFromOnPrem,
      'Disabled users': users.DisabledUsers,
      'Signed in': users.SignedIn,
      'Never signed in': users.NeverSignedIn,
      'Stale members': users.StaleMember
    }
  }))), show('mfa-coverage') && /*#__PURE__*/React.createElement("div", {
    className: "tenant-pair"
  }, strengthCard, /*#__PURE__*/React.createElement(TenantCard, {
    title: "Registration and capability",
    icon: "lock",
    source: link('03-MFA-Report.csv', true),
    note: extras?.registration && 'Each rate excludes unknown values. SSPR means self-service password reset.'
  }, /*#__PURE__*/React.createElement(TenantRates, {
    rates: extras?.registration,
    labels: {
      IsMfaRegistered: 'MFA registered',
      IsMfaCapable: 'MFA capable',
      IsSsprRegistered: 'SSPR registered',
      IsSsprCapable: 'SSPR capable',
      IsPasswordlessCapable: 'Passwordless capable'
    }
  }))), ['licenses', 'privileged-roles', 'email-auth'].some(show) && /*#__PURE__*/React.createElement("div", {
    className: "flex tenant-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Directory and email"), sections?.pages.inventory && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('inventory')
  }, "Browse the full inventory →")), show('licenses') && /*#__PURE__*/React.createElement(TenantInventory, {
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
    SharingLevel: 'SharePoint external sharing limit',
    OneDriveSharingLevel: 'OneDrive external sharing limit',
    DefaultLinkType: 'Default link type'
  }, data.sharepointConfig && 'The more restrictive organization or site limit applies. A default link type describes a sharing choice. Check actual permissions for access.'), facts('Device compliance', data.deviceStats, '13-Device-Summary.csv'), show('hybrid-sync') && facts('Hybrid sync', sync, hybrid?.entraOnly ? '01-Tenant-Info.csv' : '23-Hybrid-Sync.csv', {
    pwHashSync: 'Password hash sync',
    entraOnly: 'Entra only'
  }, hybrid?.entraOnly && 'Only Entra-side synchronization data was supplied.'), adRead ? facts('Active Directory security', {
    securityFindings,
    highRiskFindings
  }, '26-AD-Security.csv') : /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "Active Directory security"), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Not collected in this run. It needs the optional Active Directory section and access to a domain controller."), adItems && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('secure-score')
  }, "See what Defender for Identity reports (", adItems.items.length, " items)"))), intuneCoverage);
}

// CIS device benchmarks compared with Intune policies. The scores come from the
// checks, so every report has them. The recommendations are a source table.
const ReportBaselines = (() => {
  const benchmarks = [['Windows 11', [['001', 'Level 1'], ['002', 'Level 2'], ['003', 'BitLocker']]], ['Defender Antivirus', [['004', 'Level 1'], ['005', 'Level 2']]], ['Microsoft Edge', [['006', 'Level 1'], ['007', 'Level 2']]], ['Microsoft Office', [['008', 'Level 1'], ['009', 'Level 2']]]];
  const set = {
    id: 'baselines',
    label: 'Baseline recommendations',
    file: '15o-Intune-Baseline-Detail.csv',
    section: 'Intune'
  };
  const wrong = status => status === 'Fail' || status === 'Warning';
  const shows = {
    fix: wrong,
    review: status => status === 'Review'
  };
  const showLabels = {
    fix: 'To fix',
    review: 'Not confirmed'
  };
  function counts(row) {
    const {
      Benchmark: benchmark = '',
      Passed,
      OtherValue,
      Disagree,
      NotConfirmed,
      Total
    } = ReportEvidence.details(row).raw || {};
    if (![Passed, OtherValue, Disagree, NotConfirmed].every(Number.isInteger) || !(Total > 0)) return null;
    return {
      benchmark,
      total: Total,
      fix: OtherValue + Disagree,
      review: NotConfirmed,
      pass: Passed,
      percent: Math.floor(100 * Passed / Total),
      outcomes: {
        Pass: Passed,
        Fail: OtherValue,
        Warning: Disagree,
        Review: NotConfirmed
      }
    };
  }
  // One entry per benchmark that this run has a result for. A redacted copy has
  // the results as findings, but neither the counts nor the settings.
  function groups(model) {
    if (model.data.redacted) return [];
    return benchmarks.map(([name, profiles]) => {
      const found = profiles.flatMap(([number, label]) => {
        const id = 'INTUNE-BASELINE-' + number;
        const row = model.findings.find(item => item.checkId?.replace(/\.\d+$/, '') === id);
        return row ? [{
          id,
          label,
          name: name + ' ' + label,
          row,
          stats: counts(row)
        }] : [];
      });
      return {
        name,
        benchmark: found.find(item => item.stats)?.stats.benchmark || '',
        profiles: found
      };
    }).filter(group => group.profiles.length);
  }
  return {
    set,
    shows,
    showLabels,
    groups,
    counts
  };
})();
const baselineColumns = [{
  key: 'Recommendation',
  label: 'CIS ID'
}, {
  key: 'Title',
  label: 'Setting'
}, {
  key: 'Status',
  label: 'Result',
  render: r => /*#__PURE__*/React.createElement("strong", {
    "data-result": r.Status
  }, ReportModel.statusLabel(r.Status))
}, {
  key: 'CurrentValue',
  label: 'Current value'
}, {
  key: 'Policies',
  label: 'Policies'
}, {
  key: 'Section',
  label: 'Section'
}, {
  key: 'Benchmark',
  label: 'Benchmark',
  hidden: true
}, {
  key: 'Profile',
  label: 'Profile',
  hidden: true
}, {
  key: 'Reason',
  label: 'Reason',
  hidden: true
}, {
  key: 'SettingId',
  label: 'Setting ID',
  hidden: true
}];
const baselineFacets = ['Benchmark', 'Profile', 'Section', 'Status'].map(key => baselineColumns.find(c => c.key === key));
function BaselineScores({
  groups,
  picked,
  show,
  open
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "card cmp-list"
  }, /*#__PURE__*/React.createElement("div", {
    className: "cmp-grid cmp-head",
    "aria-hidden": "true"
  }, /*#__PURE__*/React.createElement("span", null, "Profile"), /*#__PURE__*/React.createElement("span", null, "Settings"), /*#__PURE__*/React.createElement("span", null, "To fix"), /*#__PURE__*/React.createElement("span", null, "Not confirmed"), /*#__PURE__*/React.createElement("span", null, "Set as recommended")), groups.map(({
    name,
    benchmark,
    profiles
  }) => /*#__PURE__*/React.createElement(React.Fragment, {
    key: name
  }, /*#__PURE__*/React.createElement("h3", {
    className: "cmp-benchmark"
  }, name, benchmark && /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, benchmark)), profiles.map(({
    id,
    label,
    name: full,
    row,
    stats
  }) => /*#__PURE__*/React.createElement("div", {
    key: id,
    className: "cmp-grid",
    "data-picked": picked === id || undefined
  }, /*#__PURE__*/React.createElement("button", {
    className: "cmp-link cmp-name",
    onClick: () => open(id)
  }, label), stats ? /*#__PURE__*/React.createElement(React.Fragment, null, [['', stats.total, 'settings'], ['fix', stats.fix, 'to fix'], ['review', stats.review, 'not confirmed']].map(([key, count, unit]) => /*#__PURE__*/React.createElement("button", {
    key: unit,
    className: "cmp-link cmp-count",
    disabled: !count,
    "aria-label": full + ' · ' + count + ' ' + unit,
    "aria-pressed": picked === id && (show || '') === key,
    onClick: () => open(id, key)
  }, count, /*#__PURE__*/React.createElement("span", {
    className: "cmp-narrow"
  }, " ", unit))), /*#__PURE__*/React.createElement("div", {
    className: "cmp-chart"
  }, /*#__PURE__*/React.createElement(ComplianceDistribution, {
    stats: stats
  }), /*#__PURE__*/React.createElement("span", {
    className: "cmp-rate"
  }, /*#__PURE__*/React.createElement("strong", null, stats.percent, "%"), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, stats.pass, " of ", stats.total)))) : /*#__PURE__*/React.createElement("span", {
    className: "muted cmp-nodata"
  }, ReportModel.resultLabel(row)))))));
}
function ComplianceBaselines({
  model,
  scope,
  update,
  navigate,
  preferences,
  setPreferences
}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const {
    set,
    shows,
    showLabels
  } = ReportBaselines;
  const groups = React.useMemo(() => ReportBaselines.groups(model), [model]);
  const src = ReportInventory.source(model, set.file);
  const {
    rows: all,
    local,
    error
  } = React.useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const picked = groups.flatMap(group => group.profiles).find(item => item.id === scope.check);
  const show = picked && Object.hasOwn(shows, scope.show) ? scope.show : '';
  const rows = React.useMemo(() => picked ? all?.filter(row => row.BaselineCheckId === picked.id && (!show || shows[show](row.Status))) : all, [all, picked?.id, show]);
  const open = (check, key) => update({
    check,
    show: key || undefined
  });
  // The list is below the scores, so a choice there brings it into view.
  const heading = React.useRef(null);
  React.useEffect(() => {
    if (!picked) return;
    heading.current?.scrollIntoView?.({
      block: 'start'
    });
    heading.current?.focus({
      preventScroll: true
    });
  }, [picked?.id, show]);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Assigned Intune policies compared with the CIS benchmarks, one setting at a time. “Not confirmed” means that no assigned policy sets it: Group Policy, a script, an older Intune profile type or the Windows default still can."), /*#__PURE__*/React.createElement(BaselineScores, {
    groups,
    show,
    open,
    picked: picked?.id
  }), /*#__PURE__*/React.createElement("div", {
    className: "assess inv"
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-review-head"
  }, /*#__PURE__*/React.createElement("h2", {
    ref: heading,
    tabIndex: -1
  }, picked ? picked.name + (show ? ' · ' + showLabels[show] : '') : 'All settings'), picked && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => update({
      check: undefined,
      show: undefined
    })
  }, "Show all benchmarks")), rows ? /*#__PURE__*/React.createElement(InventoryTable, {
    key: (picked?.id || '') + show,
    id: "baselines",
    title: "Device baselines",
    rows,
    src,
    navigate,
    preferences,
    setPreferences,
    columns: baselineColumns,
    facets: picked ? baselineFacets.slice(-2) : baselineFacets
  }) : /*#__PURE__*/React.createElement(InventorySource, {
    model,
    set,
    src,
    local,
    error,
    refresh
  })));
}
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
  // Without unlicensed checks this rate equals the observed one, so it is left out.
  const unlicensed = totals.scored > 0 && totals.counts.NotLicensed > 0;
  const drag = totals.observed.percent - totals.withUnlicensed.percent;
  const measures = [['Observed pass rate', totals.observed, stats.observed, 'Counts passes, failures and warnings.'], ['Pass rate with reviews', totals.readiness, stats.readiness, 'Includes manual reviews without counting them as passes.'], ...(unlicensed ? [['Pass rate with unlicensed checks', totals.withUnlicensed, stats.withUnlicensed, 'Includes checks this tenant has no license for, without counting them as passes.' + (drag > 0 ? ' ' + drag + (drag === 1 ? ' point' : ' points') + ' below the observed rate.' : '')]] : []), ['Quick wins', null, stats.quick, 'Failed checks estimated to take less effort to fix.'], ['Not licensed', null, stats.licensed, 'The required license was unavailable.'], ['Pending reviews', null, stats.manual, 'Checks still awaiting manual confirmation.']];
  const breakdown = [['kpi-critical', 'Open critical findings', model.open.filter(r => r.severity === 'critical')], ['kpi-fails', 'Failed checks', model.byStatus('Fail')], ['kpi-warnings', 'Warnings', model.byStatus('Warning')], ['kpi-passing', 'Passing checks', model.byStatus('Pass')], ['briefing-stats', 'Manual reviews', model.byStatus('Review')], ['briefing-stats', 'Information only', model.byStatus('Info')], ['kpi-notassessed', 'Not assessed', stats.unassessed]].filter(([key]) => showCard(key));
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-detail",
    id: "scoring"
  }, /*#__PURE__*/React.createElement("h1", null, "Scope and scores"), /*#__PURE__*/React.createElement("p", null, unlicensed ? 'All three rates use the same passing checks. The second adds manual reviews and the third adds checks that need another license. No rate measures compliance.' : 'Both rates use the same passing checks. Only the second includes manual reviews. Neither rate measures compliance.'), /*#__PURE__*/React.createElement(ResultGuide, null), /*#__PURE__*/React.createElement("div", {
    className: "brief-stat-grid"
  }, measures.map(([label, rate, population, text]) => /*#__PURE__*/React.createElement("button", {
    className: "card",
    key: label,
    onClick: () => inspect(label, population)
  }, /*#__PURE__*/React.createElement("span", null, label), /*#__PURE__*/React.createElement("strong", null, rate ? briefPercent(rate) : population.length), /*#__PURE__*/React.createElement("small", null, rate && rate.denominator > 0 && rate.numerator + ' of ' + rate.denominator + '. ', text)))), breakdown.length > 0 && /*#__PURE__*/React.createElement("details", {
    className: "card"
  }, /*#__PURE__*/React.createElement("summary", null, "Result counts"), /*#__PURE__*/React.createElement("p", null, totals.total, " configuration results. Informational and unassessed checks stay out of ", unlicensed ? 'the rates, apart from unlicensed checks in the third' : 'both rates', ". Critical findings overlap the status counts. Decisions affect open work only."), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, breakdown.map(([, label, population]) => /*#__PURE__*/React.createElement("button", {
    key: label,
    className: "btn",
    disabled: !population.length,
    onClick: () => inspect(label, population)
  }, label, " (", population.length, ")")))), id && /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Pass rate for mapped checks"), /*#__PURE__*/React.createElement("select", {
    "aria-label": "Headline framework",
    value: id,
    onChange: e => navigate('briefing', {
      brief: 'scores',
      framework: e.target.value
    }, true)
  }, stats.frameworks.map(key => /*#__PURE__*/React.createElement("option", {
    key: key,
    value: key
  }, data.frameworks.find(fw => fw.id === key)?.full || key)))), /*#__PURE__*/React.createElement("p", null, ratio.denominator ? briefPercent(ratio) + ' · ' + ratio.numerator + ' of ' + ratio.denominator + ' scored checks passed.' : 'No scored checks.', " ", rows.length, " results mapped to this framework."), quick.length > 0 && /*#__PURE__*/React.createElement("p", null, "If ", quick.length === 1 ? 'the quick win' : 'all ' + quick.length + ' quick wins', " passed, the pass rate would be ", Math.round(100 * (ratio.numerator + quick.length) / ratio.denominator), "%."), rows.length > 0 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect('Framework results', rows)
  }, "View mapped checks"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('compliance', {
      scope: {
        id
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
    const unassessed = ReportModel.unassessedOutcomes.filter(s => stats.outcomes[s]);
    const worst = rows.filter(r => ['Fail', 'Warning'].includes(r.status)).sort((a, b) => (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9))[0];
    return /*#__PURE__*/React.createElement("section", {
      className: "card",
      key: title
    }, /*#__PURE__*/React.createElement("h3", null, title), tile && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, tile.verdict), " ", tile.reason), tile?.metric?.value != null && /*#__PURE__*/React.createElement("p", null, tile.metric.value, " ", tile.metric.unit), tile?.missingSections.length > 0 && /*#__PURE__*/React.createElement("p", null, "Missing sections · ", tile.missingSections.join(', ')), tile?.incomplete.length > 0 && /*#__PURE__*/React.createElement("p", null, "Incomplete · ", tile.incomplete.join(', ')), /*#__PURE__*/React.createElement("p", null, stats.counts.Pass, " pass · ", stats.counts.Fail, " fail · ", stats.counts.Warning, " warning · ", stats.counts.Review, " review · ", stats.counts.Info, " info"), worst && /*#__PURE__*/React.createElement("p", null, "Highest gap severity · ", worst.severity || 'Unrated'), unassessed.map(s => /*#__PURE__*/React.createElement("button", {
      key: s,
      className: "shell-link",
      onClick: () => inspect(title + ' · ' + ReportModel.statusLabel(s), rows.filter(r => r.outcome === s))
    }, ReportModel.statusLabel(s), " (", stats.outcomes[s], ")")), rows.length > 0 && /*#__PURE__*/React.createElement("button", {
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
// The Detail sentence already says where the mail goes and what kind of place that is.
const HUNT_HIDDEN = ['Destination', 'Addresses', 'Deliveries'];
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
  const keys = [...new Set(rows.flatMap(Object.keys))].filter(key => !HUNT_HIDDEN.includes(key)).sort((a, b) => (HUNT_ORDER.indexOf(a) + 1 || 99) - (HUNT_ORDER.indexOf(b) + 1 || 99));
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
  }, /*#__PURE__*/React.createElement("h1", null, "Compromise indicators"), /*#__PURE__*/React.createElement("p", null, hunt.hits.length, " flagged · ", hunt.clean, " clear within scope · ", hunt.unavailable, " not evaluated"), /*#__PURE__*/React.createElement("p", null, "Flagged activity is a potential sign of compromise, not proof. Results cover only the checks and observation windows shown. These checks are excluded from configuration scores and the remediation plan."), hunt.partial && /*#__PURE__*/React.createElement("p", {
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
    }, /*#__PURE__*/React.createElement("summary", null, ReportModel.resultLabel(row), " · ", row.setting), /*#__PURE__*/React.createElement("p", {
      className: "hunt-lead"
    }, huntHeadline(row, evidence, total)), flagged && row.rationale && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, "Why it matters"), /*#__PURE__*/React.createElement("p", null, row.rationale)), row.remediation && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, flagged ? 'What to do' : 'Next step'), /*#__PURE__*/React.createElement("p", null, row.remediation)), table.columns.length > 0 && /*#__PURE__*/React.createElement("div", {
      className: "hunt-part"
    }, /*#__PURE__*/React.createElement("h3", null, "Events"), total !== null && total > samples.length && /*#__PURE__*/React.createElement("p", null, "Showing ", samples.length, " of ", total, ". The full list is in the collector CSV in the assessment folder."), table.same.length > 0 && /*#__PURE__*/React.createElement("p", {
      className: "hunt-same"
    }, "Every event · ", table.same.map(([k, v]) => k + ': ' + v).join(' · ')), /*#__PURE__*/React.createElement(TableWrap, {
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
    detected: briefCheckCount(hunt.hits.length).replace(/ checks?$/, '') + ' of ' + briefCheckCount(examined) + ' flagged potential signs of compromise',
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
    methods: ['Phishing-resistant sign-in', 'Make sign-in resistant to phishing', 'Phishing sites can relay a password and MFA code in real time, and text or phone-call codes can also be intercepted. Only phishing-resistant methods stop both.'],
    admin: ['Administrator access', 'Protect administrator access', 'An attacker with an administrator account can change security settings and grant access to other accounts.'],
    signin: ['Sign-in protection', 'Strengthen sign-in protection', 'Gaps in sign-in policies can let an attacker use a stolen password to access Microsoft 365.'],
    apps: ['Application permissions and consent', 'Review application access', 'Apps can retain access to Microsoft 365 data or directory settings independently of a user session.'],
    email: ['Email security', 'Review email protections', 'Weak mail controls can expose users to impersonation and phishing.'],
    external: ['External access', 'Review external access', 'Guest and sharing settings determine who outside the organization can reach its data.'],
    audit: ['Audit and investigation', 'Check audit coverage', 'Gaps in audit records can make suspicious changes harder to investigate.'],
    devices: ['Devices', 'Review device protection', 'Devices that are unmanaged or do not meet policy can still reach Microsoft 365 data.'],
    // Flagged hunt results compete for a place like any other group. They are
    // leads for a person to confirm, so the copy never states a compromise.
    compromise: ['Potential signs of compromise', 'Confirm potential signs of compromise', 'Some recent activity or settings match patterns attackers use. The same patterns are often legitimate, so each one needs a person to confirm it.'],
    // Alerts are about today, not about a setting, so they never drop off the Briefing.
    alerts: ['Open security alerts', 'Look into open security alerts', 'Microsoft security products flagged activity here that nobody has closed yet. Some alerts are false alarms, but an open one can also be an attack that is still going on.']
  };
  // Supplement the shared posture families with specific cross-workload checks.
  // Avoid classifying unrelated checks from the same workload by keyword.
  const additional = new Map([
  // One story: which MFA methods an attacker with a phished password can get past.
  ['CA-PHISHRES-001', 'methods'], ['ENTRA-AUTHMETHOD-001', 'methods'], ['ENTRA-AUTHMETHOD-002', 'methods'], ['ENTRA-AUTHMETHOD-003', 'methods'], ['ENTRA-AUTHMETHOD-004', 'methods'], ['DEFENDER-ALERTS-001', 'alerts'], ['DEFENDER-ALERTS-002', 'alerts'], ['CA-DEVICE-001', 'devices'], ['ENTRA-PERUSER-001', 'signin'], ['SPO-AUTH-001', 'signin'], ['EXO-AUTH-002', 'signin'], ['POWERBI-AUTH-002', 'apps'], ['POWERBI-AUTH-003', 'apps'], ['ENTRA-ADMINROLE-SEPARATION-001', 'admin'], ['ENTRA-SOD-001', 'admin'], ['ENTRA-SSPR-002', 'admin'], ['CA-SIGNIN-FREQ-001', 'admin'], ['FORMS-CONFIG-001', 'external'], ['FORMS-CONFIG-002', 'external'], ['SPO-CUIACCESS-001', 'external']]);
  const areaIds = Object.keys(areas);
  // Foreign and internal apps with permissions that can grant administrator access.
  const tierZeroApps = new Set(['ENTRA-ENTAPP-003', 'ENTRA-ENTAPP-010']);
  const severity = row => Object.hasOwn(PT_SEV_RANK, row.severity) ? PT_SEV_RANK[row.severity] : 9;
  const status = row => ['Fail', 'Warning', 'Review'].indexOf(row.status);
  const compare = (a = '', b = '') => a === b ? 0 : a < b ? -1 : 1;
  const base = row => ptBaseId(row.checkId) || row.setting || row.instanceId;
  // Risk-based Conditional Access that passed, credited when the method gaps remain open.
  const riskPolicies = [['CA-SIGNINRISK-001', 'risky sign-in'], ['CA-SIGNINRISK-002', 'risky sign-in'], ['CA-USERRISK-001', 'risky user']];
  const weakMethods = [[/sms|text/i, 'text-message'], [/voice|phone/i, 'phone-call'], [/email/i, 'email']];
  const list = items => items.length < 3 ? items.join(' and ') : items.slice(0, -1).join(', ') + ' and ' + items.at(-1);
  function methods(rows, passing) {
    const on = rows.filter(row => row.status === 'Fail' && ['ENTRA-AUTHMETHOD-001', 'ENTRA-AUTHMETHOD-002'].includes(base(row)));
    const names = weakMethods.filter(([pattern]) => on.some(row => pattern.test(row.setting || '') || pattern.source === 'email' && base(row) === 'ENTRA-AUTHMETHOD-002')).map(([, name]) => name);
    const weak = on.length ? 'Turn off ' + (names.length ? list(names) + ' codes' : 'weak sign-in methods') + '. ' : '';
    const needsResistantMfa = rows.some(row => base(row) === 'CA-PHISHRES-001' && row.status === 'Fail');
    const guidance = weak + (needsResistantMfa || weak ? 'Require phishing-resistant methods such as passkeys, Windows Hello or security keys, starting with administrators.' : 'Review how users approve sign-ins and which methods Microsoft Entra recommends first.');
    const policy = riskPolicies.find(([id]) => passing.has(id));
    const credit = policy && 'Your ' + policy[1] + ' policy is a good layer of protection. It challenges or blocks sign-ins that Microsoft flags as unusual. ' + 'It cannot stop a sign-in that looks normal, such as one made with a phished password and code. These settings close that gap.';
    return {
      guidance,
      credit
    };
  }
  const byRisk = (a, b) => severity(a) - severity(b) || status(a) - status(b) || Number(b.criticalExposure === true) - Number(a.criticalExposure === true) || compare(a.checkId, b.checkId) || compare(a.setting, b.setting) || compare(a.instanceId, b.instanceId);

  // Only fixed text can be shared with the aggregate executive brief.
  function commonGuidance(rows, tierZero) {
    const has = code => rows.some(row => base(row) === code && row.status === 'Fail');
    if (has('ENTRA-ADMIN-004') && has('CA-MFA-ADMIN-001')) {
      return 'Check how administrators sign in and require multifactor authentication (MFA) for every administrator role.';
    }
    if (base(rows[0]) === 'ENTRA-BREAKGLASS-001') return 'Check that administrators can use emergency accounts to regain access if normal sign-in fails.';
    if (tierZero) return 'Review apps with the most powerful permissions. Confirm who owns each app and which permissions it still needs.';
    if (has('CA-LEGACYAUTH-001') && has('CA-MFA-ALL-001')) return 'Review older sign-in methods and check whether multifactor authentication (MFA) policies cover all users.';
    return null;
  }
  function breakdown(rows) {
    // A flagged indicator is a lead, not a failed control.
    if (rows.length && rows.every(r => r.isIndicator)) {
      const strong = rows.filter(r => r.status === 'Fail').length;
      return [strong && strong + ' strong ' + (strong === 1 ? 'signal' : 'signals'), rows.length > strong && rows.length - strong + ' to review'].filter(Boolean).join(' · ');
    }
    return [['Fail', 'failure'], ['Warning', 'warning'], ['Review', 'manual review']].map(([status, label]) => {
      const count = rows.filter(r => r.status === status).length;
      return count && count + ' ' + label + (count === 1 ? '' : 's');
    }).filter(Boolean).join(' · ');
  }
  function timing(rows) {
    // Indicators are never part of the action plan, so they have no lane.
    if (rows.every(r => r.isIndicator)) return '';
    return Object.keys(briefLanes).filter(key => rows.some(r => r.effectiveLane === key)).map(key => briefLanes[key]).join(' / ');
  }
  // An exposure joins the area it affects, so one topic is one priority. Its
  // level counts like a measured check of the same severity.
  function describe(key, rows, passing = new Set(), exposures = []) {
    rows.sort(byRisk);
    const first = rows[0];
    const level = [first?.severity, ...exposures.map(item => item.level)].filter(Boolean).sort((a, b) => severity({
      severity: a
    }) - severity({
      severity: b
    }))[0];
    const worst = severity({
      severity: level
    });
    const peak = rows.filter(row => severity(row) === worst);
    const measured = peak.filter(row => row.status !== 'Review');
    const joined = exposures.filter(item => severity({
      severity: item.level
    }) === worst).length;
    const distinct = new Set(measured.map(base)).size + joined;
    const flagged = measured.find(row => row.criticalExposure === true);
    const tierZero = measured.some(row => tierZeroApps.has(base(row)));
    const area = areas[key];
    const grouped = !!area && (rows.length > 1 || ['compromise', 'alerts'].includes(key) || exposures.length > 0);
    const label = grouped ? area[0] : first?.setting || first?.checkId;
    const advice = key === 'methods' && rows.length ? methods(rows, passing) : null;
    const common = advice?.guidance || (key === 'compromise' ? 'Ask the owner of each account or app whether the activity was expected. Treat it as an incident only if nobody can explain it.' : key === 'alerts' ? 'Open each alert in the Microsoft Defender portal, agree who handles it, and close it with a classification when it is done.' : rows.length ? commonGuidance(rows, tierZero) : null);
    const guidance = common || exposures[0]?.fix || 'Start with “' + (first.setting || first.checkId) + '”. Compare the current setting with the recommendation.';
    const parts = [exposures.length && briefExposureCount(exposures.length), breakdown(rows)];
    return {
      key,
      label,
      guidance,
      credit: advice?.credit,
      rows,
      exposures,
      ids: rows.map(r => r.instanceId),
      breakdown: parts.filter(Boolean).join(' · '),
      distinct,
      flagged,
      showCurrent: key === 'alerts',
      grouped,
      headline: grouped ? area[1] : label,
      impact: area?.[2],
      common,
      level: level || 'unrated',
      rank: [worst, Number(!distinct), Number(!flagged), -distinct, Number(!tierZero), joined ? 0 : status(peak[0])]
    };
  }

  // A repeated observation never increases breadth. The stable key resolves
  // identical risk signals independently of collector and CSV ordering.
  function difference(a, b) {
    return a.rank.findIndex((value, i) => value !== b.rank[i]);
  }
  // All findings supply the passing controls that a group can credit.
  function rank(rows, all = [], exposures = []) {
    const open = new Set(all.filter(row => row.status !== 'Pass').map(base));
    const passing = new Set(all.filter(row => row.status === 'Pass').map(base).filter(id => !open.has(id)));
    const buckets = new Map();
    for (const row of rows) {
      const id = base(row);
      const key = row.isIndicator ? 'compromise' : additional.get(id) || areaIds.find(area => ptTileHasCheck(area, id)) || JSON.stringify([row.domain, id]);
      if (!buckets.has(key)) buckets.set(key, []);
      buckets.get(key).push(row);
    }
    for (const {
      area
    } of exposures) if (!buckets.has(area)) buckets.set(area, []);
    return [...buckets].map(([key, list]) => describe(key, list, passing, exposures.filter(item => item.area === key))).sort((a, b) => {
      const index = difference(a, b);
      return index < 0 ? compare(a.key, b.key) : a.rank[index] - b.rank[index];
    });
  }
  function reason(group, next) {
    // Explain the risk, not the ranking arithmetic, for this one-story group.
    if (group.key === 'methods') return 'Phishing kits that relay MFA codes in real time are widely used against Microsoft 365. ' + 'These settings decide whether a stolen password and a relayed code are enough to get in.';
    const results = group.exposures.length || next?.exposures.length;
    if (!next) return results ? 'The highest severity here is ' + group.level + '.' : group.distinct ? 'The highest severity comes from ' + briefCheckCount(group.distinct) + ' with a failure or warning.' : 'The highest severity comes from a check awaiting manual review.';
    const index = difference(group, next);
    if (index === 0) return 'The highest severity here is ' + group.level + ', compared with ' + next.level + ' for the next priority.';
    if (index === 1) return 'A failure or warning ranks ahead of a manual review at the same severity.';
    if (index === 2) return '“' + (group.flagged.setting || group.flagged.checkId) + '” is on the critical exposure list, which takes priority when severity is tied.';
    if (index === 3) return group.distinct + (results ? ' distinct checks and exposures' : ' distinct checks') + ' at this severity failed or raised warnings, compared with ' + next.distinct + ' for “' + next.label + '”. Each check counts once, and manual reviews are excluded.';
    if (index === 4) return 'This group ranks above “' + next.label + '” because Tier 0 app permissions can provide a path to Global Administrator.';
    if (index === 5) return 'A failure takes precedence over a warning when the other risk factors match.';
    return 'These priorities have the same risk rating. Either can be addressed first.';
  }
  // Email DNS gaps are one grouped priority from every lane: they are usually
  // quick DNS changes with a good return. The group ranks by risk like any other.
  const emailDns = {
    key: 'email-dns',
    match: id => /^DNS-/i.test(id)
  };
  // Only describe the types of records that actually need attention.
  function emailText(rows) {
    const auth = rows.some(r => /^DNS-(SPF|DKIM|DMARC)-/.test(base(r)));
    const transport = rows.some(r => base(r) === 'DNS-MTASTS-001');
    const routing = rows.some(r => base(r) === 'DNS-MX-001');
    if (transport && rows.every(r => base(r) === 'DNS-MTASTS-001')) return {
      label: 'Email transport security',
      headline: 'Review encryption for incoming mail',
      impact: 'An MTA-STS policy tells supporting mail servers to use an encrypted connection when delivering mail to your domain.',
      guidance: 'Ask your email administrator to verify the incoming mail encryption policy (MTA-STS) for each affected domain.'
    };
    if (auth) return {
      label: transport || routing ? 'Email authentication and delivery' : 'Email authentication',
      headline: 'Review how your domains send and receive email',
      impact: 'Email authentication helps recipients recognize messages that impersonate your organization.',
      guidance: 'Confirm which services send mail for each affected domain before changing its records.' + (routing || transport ? ' Review the flagged delivery settings separately.' : '')
    };
    return {
      label: 'Email delivery',
      headline: 'Review email delivery settings',
      impact: 'Mail servers use these records to deliver messages to your domains.',
      guidance: 'Check the delivery settings for each affected domain with your email administrator.'
    };
  }
  function email(rows) {
    if (!rows.length) return null;
    const group = describe(emailDns.key, [...rows]);
    return {
      ...group,
      ...emailText(rows),
      grouped: true,
      showCurrent: true
    };
  }
  // Insert the email group into ranked groups at its own rank.
  function place(groups, group) {
    if (!group) return groups;
    const found = groups.findIndex(other => {
      const index = difference(group, other);
      return index < 0 ? compare(group.key, other.key) < 0 : group.rank[index] < other.rank[index];
    });
    const slot = found < 0 ? groups.length : found;
    return [...groups.slice(0, slot), group, ...groups.slice(slot)];
  }
  // Three groups by default. When more than three groups are critical, extend
  // the list to reach them, up to five.
  function top(groups) {
    const critical = groups.filter(group => group.level === 'critical');
    return groups.slice(0, critical.length > 3 ? Math.min(5, groups.lastIndexOf(critical.at(-1)) + 1) : 3);
  }
  // The downloadable brief can use these fixed categories, never a setting,
  // domain, or guidance interpolated from the underlying record.
  function publicTopic(group) {
    if (group.key === emailDns.key) {
      const {
        label,
        guidance
      } = emailText(group.rows);
      return [label, guidance];
    }
    if (!areaIds.includes(group.key)) return null;
    const [label,, impact] = areas[group.key];
    return [label, group.common || impact];
  }
  // An open alert of high severity counts from every lane.
  const isAlert = row => base(row) === 'DEFENDER-ALERTS-001';
  return {
    rank,
    reason,
    email,
    place,
    top,
    publicTopic,
    breakdown,
    timing,
    isEmail: emailDns.match,
    isAlert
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

// Without an index the row carries no rank number.
function BriefPriority({
  id,
  group,
  next,
  index,
  openFinding,
  navigate,
  leadShown
}) {
  const {
    rows,
    label,
    level,
    exposures
  } = group;
  const inHeadline = leadShown && index === 0;
  const timing = BriefPriorities.timing(rows);
  const fixes = [...new Set([group.grouped && !inHeadline && group.guidance, ...exposures.map(item => item.fix)])].filter(Boolean);
  return /*#__PURE__*/React.createElement("article", {
    className: "brief-risk"
  }, /*#__PURE__*/React.createElement("details", {
    id: id
  }, /*#__PURE__*/React.createElement("summary", {
    className: "brief-priority"
  }, /*#__PURE__*/React.createElement("b", {
    className: "brief-rank"
  }, index === undefined ? '' : String(index + 1).padStart(2, '0')), /*#__PURE__*/React.createElement("span", {
    className: "brief-name"
  }, /*#__PURE__*/React.createElement("strong", null, label), /*#__PURE__*/React.createElement("small", null, /*#__PURE__*/React.createElement("b", {
    "data-severity": level
  }, level), " · ", group.breakdown, timing && /*#__PURE__*/React.createElement("span", {
    className: "brief-timing"
  }, timing))), exposures.length ? exposures.map(item => /*#__PURE__*/React.createElement("span", {
    key: item.id,
    className: "brief-impact"
  }, item.sentence)) : group.impact && /*#__PURE__*/React.createElement("span", {
    className: "brief-impact"
  }, group.impact), /*#__PURE__*/React.createElement("span", {
    className: "brief-expand"
  }, rows.length ? briefCheckCount(rows.length) : 'How we know', " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-reason"
  }, group.credit && !inHeadline && /*#__PURE__*/React.createElement("p", null, group.credit), fixes.length > 0 && /*#__PURE__*/React.createElement(BriefSection, {
    title: "What to do"
  }, fixes.map(text => /*#__PURE__*/React.createElement("p", {
    key: text
  }, text))), exposures.map(item => /*#__PURE__*/React.createElement(BriefExposure, {
    key: item.id,
    named: exposures.length > 1,
    item,
    openFinding,
    navigate
  })), rows.length > 0 && /*#__PURE__*/React.createElement(BriefSection, {
    title: exposures.length ? 'Related checks' : 'Checks'
  }, /*#__PURE__*/React.createElement(BriefChecks, {
    rows,
    openFinding,
    showCurrent: !!group.showCurrent
  })), /*#__PURE__*/React.createElement("div", {
    className: "brief-followup"
  }, group.key === 'compromise' ? /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('briefing', {
      brief: 'hunt'
    })
  }, "Review indicators ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  })) : rows.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', {
      layout: 'list',
      ids: group.ids,
      title: label
    })
  }, rows.length === 1 ? 'Plan this check' : 'Plan these checks', " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  })), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "How was this ranked?"), /*#__PURE__*/React.createElement("p", null, BriefPriorities.reason(group, next)))))));
}

// Exposures and flagged indicators have no other home on the Briefing, and email
// checks can come from a later lane. Keep the ones that rank below the list one
// click away. They are a selection of the full ranking, so numbering them would
// show gaps.
function BriefMore({
  groups,
  order,
  after,
  openFinding,
  navigate
}) {
  const [expanded, setExpanded] = useState(false);
  const printing = usePrinting();
  if (!groups.length) return null;
  return /*#__PURE__*/React.createElement(React.Fragment, null, (expanded || printing) && groups.map(group => /*#__PURE__*/React.createElement(BriefPriority, {
    key: group.key,
    group,
    openFinding,
    navigate,
    next: after[order.indexOf(group)]
  })), /*#__PURE__*/React.createElement("div", {
    className: "brief-critical"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-expanded": expanded,
    onClick: () => setExpanded(!expanded)
  }, expanded ? 'Hide lower priorities' : 'Also found · ' + groups.map(group => group.label).join(', '), " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 16
  }))));
}
function BriefCritical({
  rows,
  priorities,
  lane,
  openFinding
}) {
  const [opened, setExpanded] = useState(false);
  const printing = usePrinting();
  const expanded = opened || printing;
  const included = priorities.flatMap(group => group.rows).filter(row => !row.isIndicator && row.severity === 'critical' && row.effectiveLane === lane).length;
  const count = rows.length === 1 ? '1 critical check' : rows.length + ' critical checks';
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-critical"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-expanded": expanded,
    "aria-controls": "brief-critical-list",
    "data-print": "",
    onClick: () => setExpanded(!expanded)
  }, printing ? '' : expanded ? 'Hide' : rows.length === 1 ? 'Show' : 'Show all', " ", count, " · ", briefLanes[lane], /*#__PURE__*/React.createElement(ShellIcon, {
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
  function ranked(rows) {
    const list = [...rows].sort((a, b) => (PT_SEV_RANK[a.severity] ?? 9) - (PT_SEV_RANK[b.severity] ?? 9) || ['Fail', 'Warning', 'Review'].indexOf(a.status) - ['Fail', 'Warning', 'Review'].indexOf(b.status));
    // A fix that is unsafe before another one never comes before it.
    for (const row of list.filter(item => item.fixFirst)) {
      const from = list.indexOf(row);
      const last = list.map(item => ptBaseId(item.checkId)).lastIndexOf(row.fixFirst.checkId);
      if (last > from) list.splice(last, 0, ...list.splice(from, 1));
    }
    return list;
  }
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
    const collectors = model.collection.collectors.filter(c => c?.Section === 'Compromise');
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
  // Shared with the public brief. Use fixed workload names only, never the
  // supplied collector name, section or error. DNS may succeed without EXO.
  const sourceNames = new Map([['Mailbox Summary', 'Exchange Online'], ['Mail Flow', 'Exchange Online'], ['EXO Email Policies', 'Exchange Online'], ['EXO Security Config', 'Exchange Online'], ['DNS Security Config', 'Email DNS'], ['DNS Email Authentication', 'Email DNS'], ['Defender Policies', 'Defender policies'], ['Defender Security Config', 'Defender policies'], ['DLP Policies', 'Data loss prevention'], ['Compliance Security Config', 'Purview'], ['Purview Retention Config', 'Purview'], ['SharePoint Security Config', 'SharePoint'], ['Teams Security Config', 'Teams'], ['Forms Security Config', 'Forms']]);
  const sectionNames = new Map([['Tenant', 'Tenant'], ['Identity', 'Identity'], ['Licensing', 'Licensing'], ['Email', 'Email'], ['Intune', 'Intune'], ['Security', 'Security'], ['Collaboration', 'Collaboration'], ['PowerBI', 'Power BI'], ['PowerPlatform', 'Power Platform'], ['Hybrid', 'Hybrid identity'], ['Inventory', 'Inventory'], ['ActiveDirectory', 'Active Directory'], ['SOC2', 'SOC 2'], ['ValueOpportunity', 'Value Opportunity'], ['Compromise', 'Compromise investigation']]);
  function collectorGaps(collectors) {
    const groups = new Map([['Skipped', 'skipped'], ['Failed', 'failed'], ['Partial', 'partial'], ['Other', 'with other issues']]);
    const rows = collectors.filter(c => c?.Status !== 'Complete' || c.Error);
    return [...groups].flatMap(([key, label]) => {
      const affected = rows.filter(c => (groups.has(c?.Status) ? c.Status : 'Other') === key);
      if (!affected.length) return [];
      const areas = new Set(affected.map(c => sourceNames.get(c?.Collector) || sectionNames.get(c?.Section) || 'Other sources'));
      return [affected.length + ' ' + label + ' (' + [...areas].join(', ') + ')'];
    }).join(' · ');
  }
  // A customized report can leave flagged indicators or exposures out of the priorities.
  function project(model, {
    showIndicators = true,
    showExposures = true
  } = {}) {
    const rows = model.findings;
    const visible = model.open.filter(r => !r.hidden);
    const lane = ['now', 'soon', 'later'].find(l => visible.some(r => r.effectiveLane === l));
    const selected = ranked(visible.filter(r => r.effectiveLane === lane));
    const rankedGroups = BriefPriorities.rank(selected, rows);
    // Email DNS gaps form one group drawn from every lane (see BriefPriorities).
    const isEmail = r => BriefPriorities.isEmail(r.checkId);
    const found = hunt(model);
    const flagged = showIndicators ? found.hits.filter(r => !r.hidden) : [];
    const alerts = ranked(visible.filter(r => BriefPriorities.isAlert(r) && !selected.includes(r)));
    const order = BriefPriorities.place(BriefPriorities.rank([...selected.filter(r => !isEmail(r)), ...alerts, ...flagged], rows, showExposures ? ReportExposures.build(model) : []), BriefPriorities.email(ranked(visible.filter(isEmail))));
    const priorities = BriefPriorities.top(order);
    const more = order.slice(priorities.length).filter(group => group.exposures.length || ['compromise', 'email-dns', 'alerts'].includes(group.key));
    // Explain each place against the next ranked group.
    const after = order.map((group, i) => order[i + 1]);
    return {
      lane,
      selected,
      hidden: model.open.length - visible.length,
      priorities,
      more,
      order,
      after,
      hunt: found,
      collectorGaps: collectorGaps(model.collection.collectors),
      critical: rankedGroups.flatMap(group => group.rows.filter(row => row.severity === 'critical')),
      observed: rows.filter(r => ['Fail', 'Warning', 'Pass'].includes(r.status)),
      readiness: rows.filter(r => ['Fail', 'Warning', 'Pass', 'Review'].includes(r.status)),
      withUnlicensed: rows.filter(r => ['Fail', 'Warning', 'Pass', 'NotLicensed'].includes(r.status)),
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
const briefNames = items => items.length < 2 ? items.join('') : items.slice(0, -1).join(', ') + ' and ' + items.at(-1);
const briefExposureCount = n => n + (n === 1 ? ' exposure' : ' exposures');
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
  const scope = briefLanes[lane];
  const totalLabel = selected.length === 1 ? 'Open check' : 'Open checks';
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
  // The control that opened a list closes it again and keeps focus.
  const toggle = status => active && filter === status ? ReactDOM.flushSync(() => setFilter(null)) : expand(status);
  const control = status => ({
    'aria-controls': 'brief-work-list',
    'aria-expanded': !!active && filter === status,
    onClick: () => toggle(status)
  });
  let offset = 0;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "brief-counts",
    ref: chart,
    "aria-labelledby": "brief-work-title"
  }, /*#__PURE__*/React.createElement("h2", {
    className: "eyebrow",
    id: "brief-work-title"
  }, {
    now: 'Needs attention now',
    soon: 'Plan for next',
    later: 'Schedule for later'
  }[lane]), /*#__PURE__*/React.createElement("div", {
    className: "brief-chart"
  }, /*#__PURE__*/React.createElement("button", {
    className: "brief-ring",
    "aria-describedby": "brief-work-title",
    ...control('all'),
    title: 'View open checks · ' + scope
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
      onClick: () => toggle(status)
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
  }, "Close ", active.label.toLowerCase(), " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 16
  }))), /*#__PURE__*/React.createElement(BriefChecks, {
    key: filter,
    rows: active.rows,
    openFinding: openFinding
  }))));
}
function AssessmentSnapshot({
  model,
  stats,
  inspect,
  show,
  navigate
}) {
  const {
    total,
    counts,
    scored,
    observed,
    readiness,
    unassessed,
    other
  } = model.totals;
  const reasons = ReportModel.unassessedReasons(model.totals);
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-snapshot",
    "aria-label": "Assessment overview"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessment overview"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('scores')
  }, "Scope and scores ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), /*#__PURE__*/React.createElement("div", {
    className: "brief-strip"
  }, /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('All assessment results', model.findings)
  }, /*#__PURE__*/React.createElement("span", null, "Configuration checks"), /*#__PURE__*/React.createElement("strong", null, total), /*#__PURE__*/React.createElement("small", null, counts.Info ? counts.Info + ' for information only' : 'All recorded results', other ? ' · ' + other + ' other' : '')), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Observed pass rate', stats.observed)
  }, /*#__PURE__*/React.createElement("span", null, "Observed pass rate"), /*#__PURE__*/React.createElement("strong", null, briefPercent(observed)), /*#__PURE__*/React.createElement("small", null, scored ? counts.Pass + ' of ' + scored + ' scored checks passed' : 'No scored checks')), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Pass rate with reviews', stats.readiness)
  }, /*#__PURE__*/React.createElement("span", null, "Pass rate with reviews"), /*#__PURE__*/React.createElement("strong", null, briefPercent(readiness)), /*#__PURE__*/React.createElement("small", null, readiness.denominator ? counts.Pass + ' of ' + readiness.denominator + ' passed · ' + counts.Review + (counts.Review === 1 ? ' manual review' : ' manual reviews') : 'No eligible checks')), /*#__PURE__*/React.createElement("button", {
    onClick: () => inspect('Unassessed checks', stats.unassessed)
  }, /*#__PURE__*/React.createElement("span", null, "Unassessed"), /*#__PURE__*/React.createElement("strong", null, unassessed), /*#__PURE__*/React.createElement("small", null, reasons.join(' · ') || 'No checks in this category'))));
}
function Briefing({
  model,
  route,
  navigate,
  openFinding,
  overrides
}) {
  const showCard = key => !overrides.hiddenElements.includes(key);
  const showIndicators = showCard('briefing-indicators'),
    showExposures = showCard('briefing-exposures');
  const stats = useMemo(() => ReportBriefing.project(model, {
    showIndicators,
    showExposures
  }), [model, showIndicators, showExposures]);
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
  if (!model.totals.total && hunt.state !== 'absent' && !panel) return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(HuntBriefing, {
    hunt,
    show,
    navigate
  }), /*#__PURE__*/React.createElement(CoverageGlance, {
    model,
    navigate
  }));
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
  }, /*#__PURE__*/React.createElement("h1", null, "Critical exposure checklist"), /*#__PURE__*/React.createElement("p", null, "These selected safeguards include all results, even checks that passed or could not be assessed. Severity varies by check."), /*#__PURE__*/React.createElement(ResultIndex, {
    rows: exposure,
    route,
    navigate,
    openFinding
  }));
  const lead = priorities[0];
  const first = lead && model.get(lead.ids[0]);
  const reviewLabel = !lead ? 'Review collection' : !first ? 'See how we know' : lead.ids.length === 1 ? 'Review this finding' : lead.key === 'compromise' ? 'Review ' + lead.ids.length + ' flagged checks' : 'Review ' + lead.ids.length + ' ' + (lead.grouped ? lead.label.toLowerCase() : 'related') + ' checks';
  const incomplete = collection.state !== 'Complete';
  const priorityId = lead && showCard('briefing-actions') ? 'brief-first-priority' : undefined;
  const openCount = model.open.length - hidden;
  function review() {
    if (!lead) return navigate('assessment', {
      tab: 'collection'
    });
    // A customized report can hide First priorities while keeping the recommendation.
    if (!priorityId) {
      const ids = first ? lead.ids : lead.exposures.flatMap(item => item.chain.map(step => step.findingId).filter(Boolean));
      return ids.length ? openFinding(ids[0], 'finding', ids) : navigate('assessment', {
        tab: 'sources'
      });
    }
    const priority = document.getElementById(priorityId);
    priority.open = true;
    focusBriefSection(priority, priority.querySelector('summary'));
  }
  // Flagged indicators rank with the other priorities. When they are not listed
  // there, a link below keeps them reachable.
  const huntListed = !!priorityId && stats.order.some(group => group.key === 'compromise');
  const huntLabels = {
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
  }, !showCard('briefing-verdict') && /*#__PURE__*/React.createElement("h1", null, "Executive briefing"), showCard('briefing-verdict') && /*#__PURE__*/React.createElement("div", {
    className: "card brief-lead"
  }, /*#__PURE__*/React.createElement("div", {
    className: "brief-story"
  }, lead ? /*#__PURE__*/React.createElement("div", {
    className: "brief-scope"
  }, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "Top priority"), /*#__PURE__*/React.createElement("span", null, first && briefCheckCount(lead.ids.length) + ' · ', lead.breakdown)) : /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Executive briefing"), /*#__PURE__*/React.createElement("h1", null, lead ? lead.headline : !totals.total ? 'No configuration checks recorded' : hidden ? 'All open work is hidden' : incomplete ? 'Review assessment coverage' : 'No configuration actions open'), lead?.credit && /*#__PURE__*/React.createElement("p", null, lead.credit), lead?.exposures.map(item => /*#__PURE__*/React.createElement("p", {
    key: item.id
  }, /*#__PURE__*/React.createElement("strong", null, item.sentence))), lead?.grouped ? /*#__PURE__*/React.createElement("p", null, lead.guidance) : first ? /*#__PURE__*/React.createElement("p", null, verb[first.status], " · ", first.severity || 'Unrated', " severity · ", first.domain || first.section, ".", ' ', first.remediation && first.remediation.length <= 170 ? first.remediation : 'Review the observations and recommended settings.') : /*#__PURE__*/React.createElement("p", null, totals.scored ? totals.counts.Pass + ' of ' + totals.scored + ' scored checks passed.' : 'No observed pass rate is available.', ' ', collection.scope), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    "aria-controls": priorityId,
    onClick: review
  }, reviewLabel, " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: priorityId ? 'down' : 'forward'
  })), openCount > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', Object.keys(briefLanes).every(id => ReportBriefing.laneVisible(overrides, id)) ? {} : {
      layout: 'list'
    })
  }, "View action plan (", openCount, " open) ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  })))), lane && /*#__PURE__*/React.createElement(BriefWork, {
    key: lane,
    selected,
    lane,
    openFinding
  })), model.elsewhere.length > 0 && /*#__PURE__*/React.createElement("p", null, "The Briefing and the plan cover ", briefNames(model.applicable), ". ", briefCheckCount(model.elsewhere.length), " that ", model.elsewhere.length === 1 ? 'belongs' : 'belong', " only to other frameworks ", model.elsewhere.length === 1 ? 'has its' : 'have their', " own list and still ", model.elsewhere.length === 1 ? 'counts' : 'count', " in the pass rates.", ' ', /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', {
      mode: 'elsewhere',
      layout: 'list'
    })
  }, "View the other ", model.elsewhere.length === 1 ? 'check' : 'checks', " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  }))), hidden > 0 && /*#__PURE__*/React.createElement("p", null, briefCheckCount(hidden), " hidden from priorities. Scores include all observations."), priorityId && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("div", {
    className: "brief-heading"
  }, /*#__PURE__*/React.createElement("h2", null, "Where to start"), lane && /*#__PURE__*/React.createElement("button", {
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
    leadShown: showCard('briefing-verdict'),
    openFinding,
    navigate
  })), /*#__PURE__*/React.createElement(BriefMore, {
    groups: stats.more,
    order: stats.order,
    after: stats.after,
    openFinding,
    navigate
  }), stats.critical.length > 0 && /*#__PURE__*/React.createElement(BriefCritical, {
    key: lane,
    rows: stats.critical,
    priorities,
    lane,
    openFinding
  }))), huntLabels[hunt.state] && (hunt.state !== 'clear' || showIndicators) && /*#__PURE__*/React.createElement("div", {
    className: 'brief-notice ' + hunt.state
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, huntLabels[hunt.state])), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, "Review indicators ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), showCard('briefing-stats') && totals.total > 0 && /*#__PURE__*/React.createElement(AssessmentSnapshot, {
    model,
    stats,
    inspect,
    show,
    navigate
  }), /*#__PURE__*/React.createElement(CoverageGlance, {
    model,
    navigate
  }), showCard('briefing-stats') && /*#__PURE__*/React.createElement(SpoEntry, {
    model,
    navigate
  }), /*#__PURE__*/React.createElement("div", {
    className: "flex brief-links"
  }, hunt.state === 'detected' && !huntListed && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, "Potential signs of compromise (", hunt.hits.length, ")"), hunt.state === 'clear' && !showCard('briefing-indicators') && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('hunt')
  }, "Review indicators"), (!showCard('briefing-stats') || !totals.total) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('scores')
  }, "Scope and scores"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('areas')
  }, "Areas and domains"), exposure.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => show('critical')
  }, "Critical exposure checklist · All statuses (", exposure.length, ")"), reportSections(model).pages.changes && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('changes')
  }, "Changes since baseline")));
}
reportViews.briefing = Briefing;

// Configuration analysis only. Never mutate findings, infer group membership,
// combine partial policies into universal coverage or use policy names as keys.
const CaAnalysis = (() => {
  const clients = {
    browser: 'Browser',
    mobileAppsAndDesktopClients: 'Mobile & desktop',
    exchangeActiveSync: 'ActiveSync',
    other: 'Other legacy'
  };
  const extraControls = {
    approvedApplication: 'Approved client app',
    compliantApplication: 'App protection',
    passwordChange: 'Password change',
    terms: 'Terms of use',
    custom: 'Custom control'
  };
  const protections = {
    mfa: 'MFA',
    strength: 'Authentication strength',
    compliantDevice: 'Compliant device',
    domainJoinedDevice: 'Hybrid joined device',
    ...extraControls,
    session: 'Session controls',
    block: 'Block access'
  };
  const states = {
    enabled: 'Enabled',
    enabledForReportingButNotEnforced: 'Report-only',
    disabled: 'Disabled'
  };
  const audiences = ['Users', 'Groups', 'Roles'];
  const text = x => typeof x === 'string' && !!x.trim();
  const array = x => Array.isArray(x) && x.every(text);
  const same = (a, b) => String(a).toLowerCase() === String(b).toLowerCase();
  const has = (xs, x) => xs.some(v => same(v, x));
  const all = xs => has(xs, 'all');
  // Office 365 explicitly contains SharePoint Online. Avoid assuming that
  // selecting the whole suite is equivalent to selecting this one member.
  const sharePointId = '00000003-0000-0ff1-ce00-000000000000';
  const targetsApp = (ids, id) => all(ids) || has(ids, id) || same(id, sharePointId) && has(ids, 'Office365');
  const unknownGroup = id => !has(['All', 'Office365', 'MicrosoftAdminPortals'], id) && !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id);
  function appsIntersect(a, b) {
    if (all(a.excludeApps) || all(b.excludeApps)) return false;
    if (all(a.includeApps) && all(b.includeApps)) return true;
    return [...a.includeApps, ...b.includeApps].some(id => !same(id, 'All') && targetsApp(a.includeApps, id) && targetsApp(b.includeApps, id) && !targetsApp(a.excludeApps, id) && !targetsApp(b.excludeApps, id));
  }
  const ids = ['includeApps', 'excludeApps', 'clients', 'platforms', 'excludePlatforms', 'locations', 'excludeLocations', 'signInRisk', 'userRisk', 'controls', 'terms', 'custom', 'contexts', 'userActions'];
  const fields = audiences.flatMap(k => ['include' + k, 'exclude' + k]);
  const clientKeys = Object.keys(clients);
  const legacy = client => client === 'exchangeActiveSync' || client === 'other';
  // Basic authentication cannot satisfy these checks. This is separate
  // from a policy whose actual grant is "block".
  const unsupported = (client, key) => legacy(client) && ['mfa', 'strength', 'compliantDevice', 'domainJoinedDevice'].includes(key);
  const isObject = x => !!x && typeof x === 'object' && !Array.isArray(x);
  function decode(row, index) {
    let d;
    try {
      d = JSON.parse(row.PolicyDetails);
    } catch {
      return null;
    }
    if (d?.version !== 1 || !text(d.id) || !text(row.DisplayName) || !Object.hasOwn(states, row.State) || !fields.every(k => array(d.assignments?.[k])) || !ids.every(k => array(d[k])) || !isObject(d.restrictions) || !Array.isArray(d.labels) || !d.labels.every(r => text(r?.id) && text(r?.name)) || d.strength != null && !text(d.strength)) return null;
    const a = d.assignments;
    const included = audiences.flatMap(kind => a['include' + kind].filter(v => !same(v, 'None')).map(id => ({
      kind,
      id
    })));
    const excluded = audiences.flatMap(kind => a['exclude' + kind].map(id => ({
      kind,
      id
    })));
    if (d.includeGuests) included.push({
      kind: 'Guests',
      id: 'Guest or external users'
    });
    if (d.excludeGuests) excluded.push({
      kind: 'Guests',
      id: 'Guest or external users'
    });
    for (const ref of [...included, ...excluded]) {
      if (ref.kind === 'Users' && same(ref.id, 'GuestsOrExternalUsers')) ref.kind = 'Guests';
    }
    for (const kind of ['Apps', 'Locations', 'Platforms']) {
      for (const id of d['exclude' + kind]) excluded.push({
        kind,
        id
      });
    }
    const controls = [...d.controls];
    if (d.strength) controls.push('strength');
    const choices = controls.length + d.terms.length + d.custom.length;
    const any = choices > 1 && !same(d.operator, 'AND');
    const block = has(controls, 'block');
    const knownMfa = /^00000000-0000-0000-0000-00000000000[234]$/.test(d.strengthId) || same(d.strengthRequirement, 'mfa');
    const offers = key => key === 'session' ? !!row.SessionControls : key === 'terms' ? !!d.terms.length : key === 'custom' ? !!d.custom.length : has(controls, key) || key === 'mfa' && knownMfa && !!d.strength;
    const optional = key => key !== 'session' && any && !(key === 'mfa' && knownMfa && choices === 2 && has(controls, 'mfa') && !!d.strength);
    const grant = [...controls.map(k => k === 'strength' ? d.strength : Object.hasOwn(protections, k) ? protections[k] : k), ...d.terms.map(() => 'Terms of use'), ...d.custom.map(() => 'Custom control')].join(same(d.operator, 'AND') ? ' AND ' : same(d.operator, 'OR') ? ' OR ' : ' / ');
    const clientList = all(d.clients) || !d.clients.length ? clientKeys : clientKeys.filter(c => has(d.clients, c));
    return {
      d,
      a,
      included,
      excluded,
      block,
      grant,
      offers,
      optional,
      knownMfa,
      clientList,
      index,
      id: d.id,
      name: row.DisplayName,
      state: row.State,
      session: row.SessionControls || '',
      created: row.CreatedDateTime || '',
      modified: row.ModifiedDateTime || '',
      enabled: row.State === 'enabled',
      preview: row.State === 'enabledForReportingButNotEnforced',
      // User actions, authentication contexts and service principal policies
      // stay in the inventory. They cannot prove user-to-cloud-app coverage.
      appPolicy: !!included.length && !!d.includeApps.length && !d.contexts.length && !d.userActions.length,
      search: Object.values(row).join(' ').toLowerCase()
    };
  }
  function inventory(model) {
    const src = ReportAssessment.sources(model).find(s => s.fileName === '05-Conditional-Access.csv');
    const table = ReportAssessment.tableFor(model, src);
    const rows = table.rows;
    const names = new Map(),
      policies = [],
      seen = new Set();
    const label = id => same(id, sharePointId) ? 'SharePoint Online' : same(id, 'Office365') ? 'Office 365' : names.get(id.toLowerCase()) || id;
    const result = {
      src,
      table,
      names,
      label,
      policies,
      complete: false
    };
    if (!rows?.length || !src.headers.includes('PolicyDetails') || new Set(src.headers).size !== src.headers.length) return result;
    rows.forEach((cells, i) => {
      const p = decode(Object.fromEntries(src.headers.map((h, j) => [h, cells[j]])), i);
      if (!p || seen.has(p.id.toLowerCase())) return;
      seen.add(p.id.toLowerCase());
      policies.push(p);
      for (const {
        id,
        name
      } of p.d.labels) names.set(id.toLowerCase(), name);
    });
    result.complete = src.status === 'Complete' && policies.length === rows.length;
    return result;
  }

  // A selected group or role represents the whole assignment, not a proven
  // list of members. Other memberships may still intersect that assignment.
  function scope(p, {
    kind,
    subject,
    app,
    platform,
    risk,
    userRisk,
    location,
    matches,
    assignment,
    label = id => id,
    describeMismatch = false
  } = {}) {
    const {
      a,
      d
    } = p;
    const reasons = [],
      exceptions = [];
    const names = ids => ids.slice(0, 3).map(label).join(', ') + (ids.length > 3 ? ' and ' + (ids.length - 3) + ' more' : '');
    if (!p.appPolicy) return null;
    const identity = assignment || matches?.get(p.id);
    if (identity?.status === 'Not targeted') return null;
    let out = subject && has(a['exclude' + kind], subject) ? 'Explicitly excluded from this policy' : '';
    if (identity?.status === 'Excluded') out = identity.note;
    if (!identity && !all(a.includeUsers) && !(subject && has(a['include' + kind], subject))) {
      if (kind === 'Users' && p.included.every(i => i.kind === 'Users' && !same(i.id, 'GuestsOrExternalUsers'))) return null;
      reasons.push(subject ? 'Membership needs verification' : 'Selected identities');
    }
    for (const [name, include, exclude, value] of [['apps', d.includeApps, d.excludeApps, app], ['platforms', d.platforms, d.excludePlatforms, platform]]) {
      const matches = name === 'apps' ? targetsApp : has;
      if (value && matches(exclude, value)) out = 'Excluded ' + name + ' · ' + label(value);
      if (name === 'apps' && same(value, sharePointId) && !out && (exclude.some(unknownGroup) || !matches(include, value) && include.some(unknownGroup))) {
        reasons.push('Verify whether the resource grouping includes SharePoint Online');
        continue;
      }
      if (name === 'apps' && same(value, 'Office365') && has(exclude, sharePointId)) reasons.push('SharePoint Online excluded from the selected suite');
      if (include.length && !all(include)) {
        if (value && !matches(include, value)) return describeMismatch ? {
          outside: 'Selected ' + name.slice(0, -1) + ' · ' + label(value) + '. This policy targets ' + names(include) + '.'
        } : null;
        if (!value) reasons.push('Selected ' + name + ' · ' + names(include));
      }
    }
    for (const [levels, choice, name] of [[d.signInRisk, risk, 'Sign-in risk'], [d.userRisk, userRisk, 'User risk']]) {
      if (levels.length && !all(levels)) {
        if (choice && !has(levels, choice)) return describeMismatch ? {
          outside: name + ' is set to ' + choice + '. This policy targets ' + levels.join(', ') + '.'
        } : null;
        if (!choice) reasons.push(name + ' · ' + levels.join(', '));
      }
    }
    // Different named locations may cover the same network.
    if (location && has(d.excludeLocations, location)) out = 'Excluded location · ' + label(location);
    if (d.locations.length && !all(d.locations) && !has(d.locations, location)) reasons.push((location ? 'Verify network overlap' : 'Selected locations') + ' · ' + names(d.locations));
    if (!d.clients.length) reasons.push('Client scope unavailable');
    reasons.push(...Object.keys(d.restrictions).map(ReportAssessment.label));
    for (const ex of p.excluded) {
      if (identity && (audiences.includes(ex.kind) || ex.kind === 'Guests')) continue;
      if (ex.kind === 'Apps' && app || ex.kind === 'Platforms' && platform || ex.kind === 'Users' && kind === 'Users' && !same(ex.id, 'GuestsOrExternalUsers')) continue;
      exceptions.push(ex);
    }
    return {
      reasons,
      exceptions,
      out,
      identity
    };
  }
  function cell(policies, key, client, filters, preview = false) {
    const results = [];
    for (const p of policies) {
      if (!p.enabled && !p.preview || !p.offers(key) || !p.clientList.includes(client)) continue;
      const match = scope(p, filters);
      if (!match) continue;
      const status = match.out ? 'Excluded' : p.preview && !preview ? 'Report-only' : match.identity?.status === 'Needs verification' ? 'Needs verification' : p.optional(key) ? 'Optional' : match.reasons.length ? 'Limited' : match.exceptions.length ? 'Exceptions' : 'Broad';
      results.push({
        p,
        ...match,
        status
      });
    }
    const order = ['Broad', 'Exceptions', 'Limited', 'Optional', 'Needs verification', 'Report-only', 'Excluded'];
    results.sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status));
    return {
      key,
      client,
      results,
      status: results[0]?.status || 'No match'
    };
  }
  function intersect(a, b, x = [], y = []) {
    const left = !a.length || all(a),
      right = !b.length || all(b);
    if (left && right) return true;
    return (left ? b : a).some(v => (left || right || has(b, v)) && !has(x, v) && !has(y, v));
  }
  function overlap(p, q) {
    if (!p.appPolicy || !q.appPolicy) return null;
    const a = p.d,
      b = q.d;
    const shared = p.clientList.filter(c => q.clientList.includes(c));
    if (!shared.length || !appsIntersect(a, b) || !intersect(a.platforms, b.platforms, a.excludePlatforms, b.excludePlatforms) || !intersect(a.signInRisk, b.signInRisk) || !intersect(a.userRisk, b.userRisk)) return null;
    for (const [one, two] of [[p, q], [q, p]]) {
      if (one.included.every(({
        kind,
        id
      }) => !same(id, 'all') && kind !== 'Guests' && (has(two.a['exclude' + kind], id) || has(one.a['exclude' + kind], id)))) return null;
    }
    const usersOnly = r => r.included.every(i => i.kind === 'Users' && !same(i.id, 'GuestsOrExternalUsers'));
    if (usersOnly(p) && usersOnly(q) && !intersect(p.a.includeUsers, q.a.includeUsers, p.a.excludeUsers, q.a.excludeUsers)) return null;
    return shared;
  }
  // Compare the *excluded* slice. Testing the original policy intersection
  // would discard a second policy targeting exactly the excluded account.
  function alternatives({
    p,
    kind,
    id
  }, active) {
    const identity = audiences.includes(kind);
    if (!p.appPolicy || !identity && !['Apps', 'Platforms', 'Locations'].includes(kind)) return [];
    const filters = identity ? {
      kind,
      subject: id
    } : kind === 'Apps' ? {
      app: id
    } : kind === 'Locations' ? {
      location: id
    } : {
      platform: id
    };
    const field = 'exclude' + kind;
    const target = identity ? p.a : p.d;
    const revised = {
      ...target,
      [field]: target[field].filter(value => !same(value, id))
    };
    const slice = identity ? {
      ...p,
      a: revised
    } : {
      ...p,
      d: revised
    };
    const matches = [];
    for (const q of active) {
      if (q === p) continue;
      const match = scope(q, filters);
      if (!match || match.out) continue;
      const shared = overlap(slice, q);
      if (shared) matches.push({
        q,
        shared
      });
    }
    return Object.keys(protections).filter(p.offers).flatMap(key => p.clientList.map(client => ({
      key,
      client,
      filters,
      candidates: matches.filter(({
        q,
        shared
      }) => shared.includes(client) && q.offers(key) && !q.optional(key)).map(({
        q
      }) => q)
    })));
  }
  function pairs(policies, preview) {
    const active = policies.filter(p => p.appPolicy && (p.enabled || preview && p.preview));
    const pairs = [];
    for (const [i, p] of active.entries()) for (const q of active.slice(i + 1)) {
      const shared = overlap(p, q);
      if (!shared) continue;
      const type = p.block !== q.block ? 'Block takes precedence' : p.grant === q.grant && p.session === q.session ? 'Similar controls' : p.session && q.session && p.session !== q.session ? 'Different sessions' : 'Combined controls';
      pairs.push({
        p,
        q,
        shared,
        type
      });
    }
    return pairs.sort((a, b) => Number(b.p.block !== b.q.block) - Number(a.p.block !== a.q.block));
  }

  // Plain-language view of every recorded condition and control, in the order
  // Entra shows them, so a reviewer never has to read the raw snapshot.
  const words = {
    apps: {
      all: 'All resources',
      none: 'None',
      office365: 'Office 365',
      microsoftadminportals: 'Microsoft Admin Portals'
    },
    actions: {
      'urn:user:registersecurityinfo': 'Register security information',
      'urn:user:registerdevice': 'Register or join devices'
    },
    platforms: {
      all: 'Any device',
      android: 'Android',
      ios: 'iOS',
      windows: 'Windows',
      windowsphone: 'Windows Phone',
      macos: 'macOS',
      linux: 'Linux'
    },
    locations: {
      all: 'Any network or location',
      alltrusted: 'All trusted networks and locations'
    },
    clients: {
      all: 'All client apps',
      ...Object.fromEntries(Object.entries(clients).map(([k, v]) => [k.toLowerCase(), v]))
    },
    risk: {
      high: 'High',
      medium: 'Medium',
      low: 'Low',
      none: 'No risk',
      minor: 'Minor',
      moderate: 'Moderate',
      elevated: 'Elevated'
    },
    flows: {
      devicecodeflow: 'Device code flow',
      authenticationtransfer: 'Authentication transfer'
    },
    guests: {
      internalguest: 'Local guest users',
      b2bcollaborationguest: 'B2B collaboration guest users',
      b2bcollaborationmember: 'B2B collaboration member users',
      b2bdirectconnectuser: 'B2B direct connect users',
      otherexternaluser: 'Other external users',
      serviceprovider: 'Service provider users'
    },
    session: {
      never: 'Never persistent',
      always: 'Always persistent',
      monitoronly: 'Monitor only',
      blockdownloads: 'Block downloads',
      mcasconfigured: 'Use custom policy'
    }
  };
  const split = v => (Array.isArray(v) ? v : String(v ?? '').split(',')).map(x => String(x).trim()).filter(Boolean);
  const word = (map, id, label = x => x) => map[String(id).toLowerCase()] ?? label(id);
  const pick = (o, key) => isObject(o) ? o[Object.keys(o).find(k => same(k, key))] : undefined;
  const none = 'Not configured';
  const listOr = (items, empty = none) => items.length ? items : empty;
  // Unknown restriction shapes stay readable without guessing their meaning.
  function plain(v) {
    if (Array.isArray(v)) return v.map(plain).join(', ');
    if (isObject(v)) return Object.entries(v).filter(([, x]) => x != null && x !== '' && !(Array.isArray(x) && !x.length)).map(([k, x]) => ReportAssessment.label(k) + ': ' + plain(x)).join(' · ');
    return String(v);
  }
  function filter(o, noun) {
    const mode = pick(o, 'mode'),
      rule = pick(o, 'rule');
    if (!rule) return plain(o);
    return (same(mode, 'exclude') ? 'Exclude ' : 'Include ') + noun + ' matching · ' + rule;
  }
  function guests(o) {
    if (!isObject(o)) return 'Guest or external users';
    const types = split(pick(o, 'guestOrExternalUserTypes')).map(t => word(words.guests, t));
    const tenants = pick(o, 'externalTenants');
    const members = split(pick(tenants, 'members'));
    const orgs = !tenants || same(pick(tenants, 'membershipKind'), 'all') ? 'All external organizations' : members.length ? 'External organizations · ' + members.join(', ') : 'Selected external organizations';
    return (types.length ? types.join(', ') : 'Guest or external users') + ' · ' + orgs;
  }
  function sessionText(value) {
    return split(String(value || '').split(';')).map(s => {
      const [key, ...rest] = s.split(':'),
        v = rest.join(':').trim();
      if (same(key, 'SignInFrequency')) return 'Sign-in frequency · every ' + v;
      if (same(key, 'PersistentBrowser')) return 'Persistent browser session · ' + word(words.session, v);
      if (same(key, 'CloudAppSecurity')) return 'Conditional Access App Control · ' + word(words.session, v);
      if (same(s, 'AppEnforcedRestrictions')) return 'App enforced restrictions';
      return s;
    });
  }
  function when(value) {
    const t = value ? new Date(value) : null;
    return !t || isNaN(t) ? value || 'Not recorded' : t.toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
  }
  function describe(p, label = x => x) {
    const {
      a,
      d
    } = p;
    const who = (kind, id) => kind === 'Users' && all([id]) ? 'All users' : kind === 'Users' && same(id, 'GuestsOrExternalUsers') ? 'Guest or external users' : kind.replace(/s$/, '') + ' · ' + label(id);
    const people = side => [...audiences.flatMap(kind => a[side + kind].filter(v => !same(v, 'None')).map(id => who(kind, id))), ...(d[side + 'Guests'] ? ['Guests · ' + guests(d[side + 'Guests'])] : [])];
    const apps = ids => ids.map(id => word(words.apps, id, label));
    const restrictions = Object.entries(d.restrictions);
    const restriction = key => restrictions.find(([k]) => same(k, key))?.[1];
    const known = ['authenticationFlows', 'devices', 'applicationFilter', 'servicePrincipalRiskLevels', 'insiderRiskLevels'];
    const resources = d.userActions.length ? [['User actions', d.userActions.map(x => word(words.actions, x))]] : d.contexts.length ? [['Authentication contexts', d.contexts.map(label)]] : [['Include', listOr(apps(d.includeApps), 'None')], ['Exclude', listOr(apps(d.excludeApps), 'None')]];
    const appFilter = restriction('applicationFilter');
    if (appFilter) resources.push(['Filter for apps', filter(appFilter, 'apps')]);
    const devices = restriction('devices'),
      flows = restriction('authenticationFlows');
    const riskLevels = key => {
      const v = restriction(key);
      return v && split(v).map(x => word(words.risk, x));
    };
    const platforms = d.platforms.length ? [['Device platforms', d.platforms.map(x => word(words.platforms, x))], ['Excluded platforms', listOr(d.excludePlatforms.map(x => word(words.platforms, x)), 'None')]] : [['Device platforms', none]];
    const locations = d.locations.length ? [['Include', d.locations.map(x => word(words.locations, x, label))], ['Exclude', listOr(d.excludeLocations.map(x => word(words.locations, x, label)), 'None')]] : [['Locations', none]];
    const controls = [...d.controls.filter(c => !same(c, 'block')).map(c => Object.hasOwn(protections, c) ? protections[c] : c), ...(d.strength ? ['Authentication strength · ' + d.strength] : []), ...d.terms.map(id => 'Terms of use · ' + label(id)), ...d.custom.map(id => 'Custom control · ' + label(id))];
    const grant = p.block ? [['Access', 'Block access']] : controls.length ? [['Access', 'Grant access'], ['Require', controls], ...(controls.length > 1 ? [['For multiple controls', same(d.operator, 'AND') ? 'Require all the selected controls' : 'Require one of the selected controls']] : [])] : [['Access', none]];
    const session = sessionText(p.session);
    const one = pairs => pairs.map(([k, v]) => [k, Array.isArray(v) && v.length === 1 ? v[0] : v]);
    return [{
      title: 'Users',
      pairs: [['Include', listOr(people('include'), 'None')], ['Exclude', listOr(people('exclude'), 'None')]]
    }, {
      title: 'Target resources',
      pairs: resources
    }, {
      title: 'Network',
      pairs: locations
    }, {
      title: 'Conditions',
      pairs: [['User risk', listOr(d.userRisk.map(x => word(words.risk, x)))], ['Sign-in risk', listOr(d.signInRisk.map(x => word(words.risk, x)))], ...[['Insider risk', 'insiderRiskLevels'], ['Service principal risk', 'servicePrincipalRiskLevels']].filter(([, k]) => riskLevels(k)).map(([t, k]) => [t, riskLevels(k)]), ...platforms, ['Client apps', d.clients.length ? d.clients.map(x => word(words.clients, x)) : 'Not recorded'], ['Filter for devices', devices ? filter(pick(devices, 'deviceFilter') || devices, 'devices') : none], ['Authentication flows', flows ? split(pick(flows, 'transferMethods') ?? plain(flows)).map(x => word(words.flows, x)) : none], ...restrictions.filter(([k]) => !known.some(x => same(x, k))).map(([k, v]) => [ReportAssessment.label(k), plain(v)])]
    }, {
      title: 'Grant',
      pairs: grant
    }, {
      title: 'Session',
      pairs: [['Controls', listOr(session, 'None')]]
    }, {
      title: 'Policy',
      pairs: [['State', states[p.state] || p.state], ['Created', when(p.created)], ['Modified', when(p.modified)], ['Policy ID', p.id]]
    }].map(x => ({
      ...x,
      pairs: one(x.pairs)
    }));
  }
  return {
    describe,
    sessionText,
    states,
    clients,
    protections,
    extraControls,
    inventory,
    scope,
    cell,
    alternatives,
    pairs,
    all,
    has,
    intersect,
    legacy,
    unsupported,
    sharePointId
  };
})();

// Basic authentication has one outcome per account and client. A direct
// denial and an impossible grant can both explain it, but count the user once.
const CaLegacy = (() => {
  const clients = {
    exchangeActiveSync: 'Exchange ActiveSync',
    other: 'Other legacy clients'
  };
  const labels = {
    direct: 'Blocked directly',
    indirect: 'Blocked by a requirement',
    conditional: 'Depends on conditions',
    unknown: 'Needs verification',
    gap: 'No block found'
  };
  const priority = ['direct', 'indirect', 'unknown', 'conditional', 'gap'];
  const reviewOrder = ['gap', 'unknown', 'conditional', 'indirect', 'direct'];
  const confirmed = key => key === 'direct' || key === 'indirect';
  function prepare(inventory, filters, preview, individual) {
    const rules = [];
    for (const p of inventory.policies) {
      if (!p.appPolicy || !p.enabled && !p.preview) continue;
      const types = p.clientList.filter(CaAnalysis.legacy);
      if (!types.length) continue;
      const grant = CaPolicyAudience.legacyGrant(p, types[0]);
      if (!grant) continue;
      // The directory resolves identity assignments separately for every
      // person. Resource, network and risk scope are shared across the scan.
      const scope = CaAnalysis.scope(p, individual ? {
        ...filters,
        label: inventory.label,
        subject: null,
        assignment: {
          status: 'In scope'
        }
      } : filters);
      if (!scope) continue;
      const restrictions = [...scope.reasons];
      if (scope.exceptions.length) restrictions.push('Excludes ' + scope.exceptions.map(e => inventory.label(e.id)).join(', '));
      rules.push({
        p,
        types,
        grant,
        out: scope.out,
        restrictions,
        reportOnly: p.preview && !preview
      });
    }
    function evaluate(person, matches, details = false) {
      const uncertain = !!person?.uncertain;
      const results = {
        exchangeActiveSync: 'gap',
        other: 'gap'
      };
      const evidence = details ? [] : null;
      for (const {
        p,
        types,
        grant,
        out,
        restrictions,
        reportOnly
      } of rules) {
        const assignment = person ? person.match(p) : matches?.get(p.id);
        if (assignment?.status === 'Not targeted') continue;
        const excluded = out || assignment?.status === 'Excluded';
        const kind = excluded || reportOnly ? 'gap' : assignment?.status === 'Needs verification' || grant.kind === 'unknown' ? 'unknown' : restrictions.length ? 'conditional' : grant.kind;
        for (const client of types) {
          if (priority.indexOf(kind) < priority.indexOf(results[client])) results[client] = kind;
        }
        if (details) {
          const why = excluded ? out || '' : reportOnly ? 'Report-only. This policy does not block access.' : kind === 'conditional' ? 'Limited to these conditions · ' + restrictions.join(', ') : assignment?.status === 'Needs verification' ? '' : grant.why;
          evidence.push({
            p,
            types,
            kind,
            why,
            note: [why, assignment?.note].filter(Boolean).join(' ')
          });
        }
      }
      for (const client of Object.keys(clients)) {
        if (uncertain || !inventory.complete && !confirmed(results[client])) results[client] = 'unknown';
      }
      return {
        results,
        evidence,
        uncertain
      };
    }
    return evaluate;
  }
  function reason(record, client) {
    if (record.uncertain) return 'Membership in the selected assignment could not be verified.';
    const kind = record.results[client];
    const relevant = record.evidence.filter(r => r.types.includes(client) && r.kind === kind);
    const rule = relevant[0];
    if (kind === 'unknown' && !rule) return 'Policy data is incomplete.';
    if (!rule) return 'No matching block in the recorded policies.';
    if (confirmed(kind)) return rule.p.name + (kind === 'indirect' ? ' · ' + rule.why : '');
    return rule.p.name + ' · ' + rule.note;
  }
  return {
    clients,
    labels,
    confirmed,
    prepare,
    reason,
    reviewOrder
  };
})();

// Many users share the same matching policies. Mount their full policy details
// only when requested, so large assignment lists are not copied into every row.
function CaAccountEvidence({
  evidence,
  inventory,
  navigate,
  showAudience
}) {
  const [open, expand] = useState(false);
  return /*#__PURE__*/React.createElement("details", {
    className: "ca-help ca-impact-detail",
    onToggle: e => expand(e.currentTarget.open)
  }, /*#__PURE__*/React.createElement("summary", null, "Why this result?"), open && evidence.map(({
    p,
    note
  }) => /*#__PURE__*/React.createElement(CaPolicy, {
    key: p.id,
    p,
    note,
    inventory,
    navigate,
    showAudience
  })));
}
function CaCoverageRoster({
  rows,
  groups,
  labels,
  initial = '',
  describe,
  filterLabel,
  inventory,
  navigate,
  showAudience,
  showUser
}) {
  const [query, search] = useState('');
  const [selection, filter] = useState(initial);
  const [page, go] = useState(0);
  const list = useMemo(() => {
    const all = selection ? groups.get(selection) : [...groups.values()].flat();
    const q = query.trim().toLowerCase();
    return q ? all.filter(r => CaUsers.search(r.user, q)) : all;
  }, [groups, selection, query]);
  const start = page * 20;
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": filterLabel
  }, [['', rows], ...groups].map(([key, items]) => items.length > 0 && /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": key === selection,
    onClick: () => {
      filter(key);
      go(0);
    }
  }, labels[key] || 'All accounts', " · ", items.length.toLocaleString()))), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Find an account", /*#__PURE__*/React.createElement("input", {
    type: "search",
    autoComplete: "off",
    value: query,
    placeholder: "Name, sign-in address or object ID",
    onChange: e => {
      search(e.target.value);
      go(0);
    }
  })), list.length > 20 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("span", null, start + 1, "–", Math.min(start + 20, list.length), " of ", list.length.toLocaleString()), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => go(page - 1)
  }, "Previous"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: start + 20 >= list.length,
    onClick: () => go(page + 1)
  }, "Next"))), list.slice(start, start + 20).map(row => {
    const {
      user
    } = row;
    const {
      kind,
      title,
      reason,
      evidence
    } = describe(row);
    return /*#__PURE__*/React.createElement("article", {
      className: "ca-impact-row",
      key: user.id
    }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => showUser(user.id)
    }, user.name || user.upn || user.id, " →"), /*#__PURE__*/React.createElement("small", null, user.upn || user.id), /*#__PURE__*/React.createElement(CaAccountTags, {
      user: user
    })), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("b", {
      "data-result": kind
    }, title), /*#__PURE__*/React.createElement("p", null, reason), !!evidence.length && /*#__PURE__*/React.createElement(CaAccountEvidence, {
      evidence,
      inventory,
      navigate,
      showAudience
    })));
  }), !rows.length && /*#__PURE__*/React.createElement("p", null, "No accounts match this assignment in the directory snapshot."), !!rows.length && !list.length && /*#__PURE__*/React.createElement("p", null, "No matching accounts in this selection."));
}
function CaLegacyBreakdown({
  client,
  rows,
  explain,
  ...props
}) {
  const {
    labels,
    reviewOrder
  } = CaLegacy;
  const groups = useMemo(() => {
    const buckets = new Map(reviewOrder.map(k => [k, []]));
    for (const row of rows) buckets.get(row.results[client]).push(row);
    return buckets;
  }, [rows, client]);
  function describe({
    user,
    results
  }) {
    const record = explain(user),
      kind = results[client];
    return {
      kind,
      title: labels[kind],
      reason: CaLegacy.reason(record, client),
      evidence: record.evidence.filter(r => r.types.includes(client))
    };
  }
  return /*#__PURE__*/React.createElement(CaCoverageRoster, {
    ...props,
    rows,
    groups,
    labels,
    describe,
    filterLabel: "Filter legacy sign-ins"
  });
}
function CaLegacySummary({
  client,
  rows,
  record,
  selected,
  choose,
  preview
}) {
  const {
    labels,
    clients
  } = CaLegacy;
  const counts = {
    direct: 0,
    indirect: 0,
    conditional: 0,
    unknown: 0,
    gap: 0
  };
  for (const row of rows || []) counts[row.results[client]]++;
  const single = counts.gap === 1 && rows.find(r => r.results[client] === 'gap').user;
  const legend = {
    direct: 'Direct block',
    indirect: 'Unmet requirement',
    conditional: 'Conditional',
    unknown: 'To verify',
    gap: 'No block found'
  };
  const n = rows?.length,
    total = counts.direct + counts.indirect;
  const kind = record ? record.results[client] : counts.gap ? 'gap' : counts.unknown || !n ? 'unknown' : counts.conditional ? 'conditional' : 'direct';
  const summary = record ? labels[kind] : !n ? 'No matching accounts' : total.toLocaleString() + ' of ' + n.toLocaleString() + (preview ? ' would be blocked' : ' blocked');
  return /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: "ca-legacy-summary",
    "data-client": client,
    "data-result": kind,
    "aria-pressed": selected,
    onClick: () => choose(client)
  }, /*#__PURE__*/React.createElement("span", {
    className: "ca-legacy-title"
  }, clients[client], " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 17
  })), /*#__PURE__*/React.createElement("strong", null, summary), record ? /*#__PURE__*/React.createElement("span", null, CaLegacy.reason(record, client)) : !!n && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", {
    className: "ca-legacy-bar",
    "aria-hidden": "true"
  }, Object.entries(counts).map(([key, count]) => count > 0 && /*#__PURE__*/React.createElement("i", {
    key: key,
    style: {
      flex: count
    },
    "data-result": key
  }))), /*#__PURE__*/React.createElement("span", {
    className: "ca-legacy-counts"
  }, Object.entries(counts).map(([key, count]) => count > 0 && /*#__PURE__*/React.createElement("span", {
    key: key,
    "data-result": key
  }, legend[key], " · ", count.toLocaleString()))), single && /*#__PURE__*/React.createElement("span", {
    className: "ca-legacy-gap"
  }, "No block found for ", /*#__PURE__*/React.createElement("b", null, single.name || single.upn || single.id), single.enabled === 'False' && ' (disabled)')));
}
function CaLegacyCoverage({
  directory,
  coverage,
  inventory,
  matches,
  preview,
  selected,
  choose,
  focus,
  navigate,
  showAudience,
  showUser
}) {
  const {
    dir,
    src
  } = directory;
  const {
    hasDirectory,
    progress,
    rows: scoped,
    accountNote,
    record,
    explain
  } = coverage;
  const client = CaAnalysis.legacy(selected) ? selected : null;
  const evidence = record && record.evidence.filter(r => r.types.includes(client));
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "card ca-legacy"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h2", null, "Is basic authentication blocked?"), /*#__PURE__*/React.createElement("p", null, "Legacy clients can’t complete MFA or prove device compliance. Either requirement can stop a sign-in.")), hasDirectory && !scoped ? /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Checking accounts · ", progress.toLocaleString(), " of ", dir.users.length.toLocaleString()) : /*#__PURE__*/React.createElement("div", {
    className: "ca-legacy-options"
  }, Object.keys(CaLegacy.clients).map(key => /*#__PURE__*/React.createElement(CaLegacySummary, {
    key: key,
    client: key,
    rows: scoped,
    selected: key === client,
    record,
    choose,
    preview
  }))), /*#__PURE__*/React.createElement("small", null, hasDirectory ? /*#__PURE__*/React.createElement(React.Fragment, null, src.status !== 'Complete' && 'Partial directory. ', accountNote, "Select a client to see accounts and reasons.") : matches ? 'Select a client to see which policies apply to this account.' : /*#__PURE__*/React.createElement(React.Fragment, null, "Policy scope only. ", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => showUser('')
  }, "Load user assignments →")))), client && /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-legacy-detail",
    key: client
  }, /*#__PURE__*/React.createElement("div", {
    ref: focus,
    tabIndex: "-1"
  }, /*#__PURE__*/React.createElement("h2", null, CaLegacy.clients[client], " · Basic authentication"), /*#__PURE__*/React.createElement("p", null, "Each account counts once. A block policy takes precedence. Otherwise, a mandatory check the client cannot satisfy can prevent access. “No block found” does not guarantee access.")), hasDirectory ? scoped && /*#__PURE__*/React.createElement(CaLegacyBreakdown, {
    key: coverage.scopeKey,
    client,
    explain,
    inventory,
    navigate,
    showAudience,
    showUser,
    rows: scoped
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("b", {
    "data-result": record.results[client]
  }, CaLegacy.labels[record.results[client]]), evidence.map(({
    p,
    note
  }) => /*#__PURE__*/React.createElement(CaPolicy, {
    key: p.id,
    p,
    note,
    inventory,
    navigate,
    showAudience
  })))));
}

// Resolve each policy against the selected sign-in once, then check its
// assignment once per account, even when it supplies several controls.
const CaModern = (() => {
  const priority = ['covered', 'unknown', 'conditional', 'excluded', 'optional', 'report', 'untargeted', 'outside', 'disabled', 'gap'];
  const labels = {
    gap: 'Not covered',
    conditional: 'Conditional',
    unknown: 'Needs verification',
    blocked: 'Access blocked',
    covered: 'Covered'
  };
  const causes = {
    excluded: 'Excluded',
    optional: 'Optional grant',
    report: 'Report-only',
    untargeted: 'Not targeted',
    outside: 'Outside sign-in scope',
    disabled: 'Policy disabled',
    gap: 'No matching policy'
  };
  const bucket = result => Object.hasOwn(labels, result) ? result : 'gap';
  function prepare(inventory, filters, preview, cells) {
    const rules = [];
    const blocks = cells.map(c => cells.findIndex(b => b.client === c.client && b.key === 'block'));
    for (const p of inventory.policies) {
      if (!p.appPolicy) continue;
      const slots = cells.filter(c => p.clientList.includes(c.client) && p.offers(c.key));
      if (!slots.length) continue;
      const scope = CaAnalysis.scope(p, {
        ...filters,
        subject: null,
        assignment: {
          status: 'In scope'
        },
        label: inventory.label,
        describeMismatch: true
      });
      const restrictions = [...(scope.reasons || [])];
      if (scope.exceptions?.length) restrictions.push('Excludes ' + scope.exceptions.map(e => inventory.label(e.id)).join(', '));
      const {
        unknown
      } = CaPolicyAudience.grants(p);
      const limits = restrictions.join(', ');
      const state = !p.enabled && !p.preview ? 'disabled' : scope.outside ? 'outside' : scope.out ? 'excluded' : p.preview && !preview ? 'report' : '';
      const skip = state === 'disabled' || state === 'outside';
      rules.push({
        p,
        slots,
        state,
        skip,
        limits,
        out: scope.out || scope.outside,
        unknown
      });
    }
    function evaluate(person, focus) {
      const results = Array(cells.length).fill('gap');
      const evidence = [];
      for (const {
        p,
        slots,
        state,
        skip,
        limits,
        out,
        unknown
      } of rules) {
        const assignment = skip ? null : person.match(p);
        const status = assignment?.status;
        for (const c of slots) {
          const i = c.slot;
          if (focus && i !== focus.slot && i !== blocks[focus.slot]) continue;
          const kind = skip ? state : status === 'Not targeted' ? 'untargeted' : state || (status === 'Excluded' ? 'excluded' : status === 'Needs verification' || !p.d.clients.length || unknown && c.key !== 'session' ? 'unknown' : p.optional(c.key) ? 'optional' : limits ? 'conditional' : 'covered');
          if (priority.indexOf(kind) < priority.indexOf(results[i])) results[i] = kind;
          if (!focus || i !== focus.slot && kind !== 'covered') continue;
          const why = {
            disabled: 'Disabled policies do not enforce controls.',
            outside: out,
            report: 'Report-only policies do not enforce controls.',
            excluded: out,
            optional: 'This policy allows another grant instead.',
            conditional: 'Limited to these conditions · ' + limits,
            unknown: !p.d.clients.length ? 'Client types are missing.' : unknown ? 'Verify the grant operator.' : '',
            covered: c.key === 'block' ? 'This policy blocks access.' : 'Required across the selection.'
          }[kind];
          evidence.push({
            p,
            kind: i === focus.slot ? kind : 'blocked',
            note: [why, assignment?.note].filter(Boolean).join(' ')
          });
        }
      }
      for (const {
        slot,
        key
      } of cells) {
        if (person.uncertain) results[slot] = 'unknown';else if (key !== 'block' && results[blocks[slot]] === 'covered') results[slot] = 'blocked';else if (!inventory.complete && results[slot] !== 'covered') results[slot] = 'unknown';
      }
      if (!focus) return results;
      const kind = results[focus.slot];
      evidence.sort((a, b) => priority.indexOf(a.kind) - priority.indexOf(b.kind));
      const first = evidence.find(e => e.kind === kind);
      const reason = person.uncertain ? 'Membership in the selected assignment could not be verified.' : first ? first.p.name + ' · ' + first.note : kind === 'unknown' ? 'The policy inventory is incomplete.' : 'No matching policy for ' + CaAnalysis.protections[focus.key] + ' on ' + CaAnalysis.clients[focus.client] + '.';
      return {
        kind,
        title: causes[kind] || labels[kind],
        reason,
        evidence
      };
    }
    return evaluate;
  }
  function counts(rows, cells) {
    const totals = cells.map(() => ({}));
    for (const {
      modern
    } of rows) {
      for (let i = 0; i < modern.length; i++) {
        const result = modern[i];
        totals[i][result] = (totals[i][result] || 0) + 1;
      }
    }
    return totals;
  }
  function summary(c, counts, total, preview) {
    if (!total) return {
      headline: 'No accounts',
      hint: 'Check assignment',
      tone: 'none'
    };
    const n = counts.covered || 0,
      block = c.key === 'block';
    const headline = n.toLocaleString() + ' of ' + total.toLocaleString() + (preview ? ' would be ' : ' ') + (block ? 'blocked' : 'covered');
    const remaining = ['blocked', ...priority.slice(1)].filter(k => counts[k]);
    const descriptions = {
      excluded: 'excluded',
      optional: 'optional',
      unknown: 'to verify',
      conditional: 'conditional',
      report: 'report-only',
      untargeted: 'not targeted',
      blocked: 'blocked instead',
      outside: 'outside scope'
    };
    const hint = remaining.slice(0, 2).map(k => descriptions[k] ? counts[k].toLocaleString() + ' ' + descriptions[k] : causes[k]).join(' · ') + (remaining.length > 2 ? ' · more' : '');
    const tone = block ? 'neutral' : n === total ? 'full' : counts.unknown || n || counts.excluded ? 'partial' : counts.conditional || counts.report || counts.optional ? 'limited' : 'none';
    return {
      headline,
      hint,
      tone
    };
  }
  return {
    prepare,
    counts,
    summary,
    labels,
    bucket
  };
})();

// The two client panels share the same population, including uncertain
// membership in a selected group/role. Only page-sized details retain evidence.
function useCaCoverageScan({
  directory,
  inventory,
  filters,
  matches,
  preview,
  matrix,
  accountScope
}) {
  const {
    dir
  } = directory;
  const hasDirectory = !!dir?.users.length && !matches;
  const cells = useMemo(() => matrix.flat(), [matrix]);
  const legacy = useMemo(() => CaLegacy.prepare(inventory, filters, preview, hasDirectory || !!matches), [inventory, filters, preview, hasDirectory, matches]);
  const modern = useMemo(() => hasDirectory && CaModern.prepare(inventory, filters, preview, cells), [hasDirectory, inventory, filters, preview, cells]);
  const identify = useMemo(() => {
    const audience = filters.subject ? [{
      kind: filters.kind,
      id: filters.subject
    }] : null;
    return user => {
      const person = CaUsers.identity(user, dir, inventory.label);
      const selection = audience && person.evaluate(audience);
      if (selection && !selection.yes.length && !selection.pending.length) return null;
      const assignments = new Map();
      return {
        uncertain: !!selection?.pending.length,
        match(p) {
          if (!assignments.has(p)) assignments.set(p, person.match(p));
          return assignments.get(p);
        }
      };
    };
  }, [filters, dir, inventory]);
  const scan = useCallback(user => {
    const person = identify(user);
    return person ? {
      results: legacy(person).results,
      modern: modern(person)
    } : {
      outside: true
    };
  }, [identify, legacy, modern]);
  const empty = useMemo(() => ({
    users: []
  }), []);
  const {
    rows: all,
    progress
  } = useCaDirectoryScan(hasDirectory ? dir : empty, scan);
  // Keep the scan independent of the toggle. Both panels and their drilldowns
  // use the same subset, without re-evaluating policies when it changes.
  const scoped = useMemo(() => all?.filter(r => !r.outside), [all]);
  const {
    rows,
    disabled,
    otherType,
    otherAdmin,
    unverified,
    accountNote
  } = useCaAccountScope(scoped, accountScope);
  const totals = useMemo(() => hasDirectory && rows && CaModern.counts(rows, cells), [hasDirectory, rows, cells]);
  const record = !hasDirectory && legacy(null, matches, true);
  const explain = user => legacy(identify(user), null, true);
  const describe = (user, cell) => modern(identify(user), cell);
  const scopeKey = [accountScope.type, accountScope.admin, accountScope.includeDisabled].join('-');
  return {
    hasDirectory,
    progress,
    rows,
    disabled,
    otherType,
    otherAdmin,
    unverified,
    scopeKey,
    accountNote,
    record,
    explain,
    describe,
    totals
  };
}
function CaModernBreakdown({
  coverage,
  cell,
  preview,
  ...props
}) {
  const {
    rows
  } = coverage;
  const block = cell.key === 'block';
  const labels = block ? {
    ...CaModern.labels,
    gap: 'No block found',
    covered: 'Blocked'
  } : CaModern.labels;
  const groups = useMemo(() => {
    const buckets = new Map(Object.keys(CaModern.labels).map(key => [key, []]));
    for (const row of rows) buckets.get(CaModern.bucket(row.modern[cell.slot])).push(row);
    return buckets;
  }, [rows, cell]);
  const initial = [...groups].find(([, items]) => items.length)?.[0] || '';
  function describe({
    user
  }) {
    const detail = coverage.describe(user, cell);
    if (detail.kind === 'covered') detail.title = preview ? block ? 'Would be blocked' : 'Would be covered' : labels.covered;
    return detail;
  }
  return /*#__PURE__*/React.createElement(CaCoverageRoster, {
    ...props,
    rows,
    groups,
    labels,
    initial,
    describe,
    filterLabel: "Filter modern coverage"
  });
}

// Compare the requirement the excluded account would have faced, independently
// of the original identity scope. A second policy must actually target that user.
const CaPolicyAudience = (() => {
  function scope(p, q) {
    const {
      has,
      all,
      intersect
    } = CaAnalysis;
    const a = p.d,
      b = q.d;
    const narrow = [],
      verify = [];
    for (const [name, left, right, x = [], y = []] of [['resources', a.includeApps, b.includeApps, a.excludeApps, b.excludeApps], ['platforms', a.platforms, b.platforms, a.excludePlatforms, b.excludePlatforms], ['sign-in risk', a.signInRisk, b.signInRisk], ['user risk', a.userRisk, b.userRisk]]) {
      if (all(x) || all(y) || !intersect(left, right, x, y)) return null;
      // The other policy must include every selected value that survives
      // the original exclusions, including when the selection is open-ended.
      if (!left.length || all(left)) {
        if (right.length && !all(right) || y.some(id => !has(x, id))) narrow.push(name);
      } else if (left.some(id => !has(x, id) && (has(y, id) || right.length && !all(right) && !has(right, id)))) {
        narrow.push(name);
      }
    }
    // Two named locations can describe overlapping networks. An extra
    // device filter, authentication flow, etc. needs separate verification.
    if (b.locations.length && !all(b.locations) && (!a.locations.length || all(a.locations) || a.locations.some(id => !has(b.locations, id))) || b.excludeLocations.some(id => !has(a.excludeLocations, id))) verify.push('locations');
    for (const [key, value] of Object.entries(b.restrictions)) {
      if (JSON.stringify(a.restrictions[key]) !== JSON.stringify(value)) verify.push(ReportAssessment.label(key));
    }
    if (!b.clients.length) verify.push('client types');
    return {
      narrow,
      verify
    };
  }
  function grants(p) {
    const d = p.d;
    const tokens = [...d.controls, ...d.terms.map(id => 'terms:' + id.toLowerCase()), ...d.custom.map(id => 'custom:' + id.toLowerCase())];
    if (d.strength) tokens.push('strength:' + (d.strengthId || '').toLowerCase());
    const operator = String(d.operator).toUpperCase();
    const unknown = tokens.length > 1 && !['AND', 'OR'].includes(operator);
    const groups = tokens.length && operator === 'OR' ? [tokens] : tokens.map(t => [t]);
    if (p.session) groups.push(['session']);
    return {
      groups,
      unknown
    };
  }

  // Each group is an OR choice. All groups are required. A candidate choice
  // only guarantees the original requirement if every way to satisfy it does.
  function satisfies(q, token, choices) {
    return choices.includes(token) || token.startsWith('strength:') && choices.includes('mfa') && q.knownMfa;
  }
  function names(choices, p) {
    return choices.map(t => {
      const key = t.split(':')[0];
      if (key === 'strength') return p.d.strength;
      return Object.hasOwn(CaAnalysis.protections, key) ? CaAnalysis.protections[key] : key;
    }).join(' OR ');
  }
  function denial(client, token) {
    return token === 'block' || CaAnalysis.unsupported(client, token.split(':')[0]);
  }
  function mechanism(choices, p) {
    return choices.includes('block') ? 'explicit block' : names(choices, p) + ' required';
  }
  function basicBlock(groups, client) {
    return groups.find(g => g.every(token => denial(client, token)));
  }
  function legacyGrant(p, client) {
    const {
      groups,
      unknown
    } = grants(p);
    const blocking = basicBlock(groups, client);
    if (unknown || !p.d.clients.length) return {
      kind: 'unknown',
      why: 'Check the client types and grant settings.'
    };
    if (blocking) return blocking.includes('block') ? {
      kind: 'direct',
      why: 'This policy blocks access directly.'
    } : {
      kind: 'indirect',
      why: 'Basic authentication cannot satisfy the requirement for ' + names(blocking, p) + '.'
    };
    if (groups.some(g => g.some(token => denial(client, token)))) {
      return {
        kind: 'unknown',
        why: 'The grant offers another option. Verify whether this client can use it.'
      };
    }
    // A session setting alone is not a block. Do not infer client support for
    // unmodeled grants such as custom controls.
    if (groups.some(g => !g.includes('session'))) return {
      kind: 'unknown',
      why: 'Verify client support for this grant.'
    };
    return null;
  }
  function plan(p, inventory, {
    legacyEffects = false
  } = {}) {
    const {
      groups,
      unknown
    } = grants(p);
    if (!p.appPolicy || !p.d.clients.length || !p.clientList.length || p.d.clients.some(id => id.toLowerCase() !== 'all' && !Object.hasOwn(CaAnalysis.clients, id)) || !groups.length || unknown || groups.flat().some(t => t === 'strength:' || !Object.hasOwn(CaAnalysis.protections, t.split(':')[0]))) {
      return {
        error: 'Verify the resource, clients and controls in Entra. This policy cannot be compared automatically.'
      };
    }
    const slots = [];
    for (const client of p.clientList) {
      // For a simulation model the basic-auth outcome once, even if more
      // than one mandatory control would prevent the sign-in. By policy
      // still compares the configured controls themselves.
      const blocking = legacyEffects && CaAnalysis.legacy(client) && basicBlock(groups, client);
      if (blocking) {
        slots.push({
          client,
          choices: blocking,
          basic: true,
          mechanism: mechanism(blocking, p),
          label: 'Basic auth block · ' + CaAnalysis.clients[client]
        });
      } else for (const choices of groups) {
        slots.push({
          choices,
          client,
          label: names(choices, p) + ' · ' + CaAnalysis.clients[client]
        });
      }
    }
    const candidates = [];
    for (const q of inventory.policies) {
      if (p.id === q.id || !q.appPolicy || !q.clientList.some(c => p.clientList.includes(c))) continue;
      const conditions = scope(p, q);
      if (!conditions) continue;
      const other = grants(q);
      const hits = [];
      for (const [i, {
        choices,
        client,
        basic
      }] of slots.entries()) {
        if (!q.clientList.includes(client)) continue;
        const matches = token => basic ? denial(client, token) : satisfies(q, token, choices);
        const guarantee = other.groups.find(g => g.every(matches));
        const required = !!guarantee;
        if (!required && !other.groups.some(g => g.some(matches))) continue;
        const verify = [...conditions.verify];
        if (other.unknown) verify.push('grant operator');
        // The flattened session description omits configuration details.
        if (choices.includes('session')) verify.push('session settings');
        const name = basic && guarantee ? q.name + ' (' + mechanism(guarantee, q) + ')' : q.name;
        hits.push({
          i,
          required,
          verify,
          name
        });
      }
      if (hits.length) candidates.push({
        q,
        hits,
        narrow: conditions.narrow
      });
    }
    return {
      slots,
      candidates,
      complete: inventory.complete
    };
  }
  function compare(plan, person, details) {
    if (plan.error) return {
      status: 'Needs verification',
      summary: plan.error,
      policies: []
    };
    const results = plan.slots.map(() => ({
      covered: [],
      partial: [],
      verify: []
    }));
    const policies = [];
    for (const {
      q,
      hits,
      narrow
    } of plan.candidates) {
      const assignment = person.match(q);
      if (assignment.status === 'Not targeted') continue;
      const notes = [];
      if (!q.enabled) notes.push('Does not enforce');
      if (assignment.status === 'Excluded') notes.push('Also excluded');
      const eligible = !notes.length;
      if (hits.some(h => !h.required)) notes.push('Optional grant');
      if (narrow.length) notes.push('Narrower ' + narrow.join(', '));
      const checks = [...new Set(hits.flatMap(h => h.verify))];
      if (checks.length) notes.push('Verify ' + checks.join(', '));
      for (const {
        i,
        required,
        verify,
        name
      } of hits) {
        if (!eligible || !required) continue;
        const result = results[i];
        if (assignment.status === 'Needs verification' || verify.length) result.verify.push(name);else if (narrow.length) result.partial.push(name);else result.covered.push(name);
      }
      if (details) policies.push({
        p: q,
        note: [...notes, assignment.note].join(' · '),
        status: assignment.status
      });
    }
    const missing = results.filter(r => !r.covered.length);
    const status = !missing.length ? 'Covered' : !plan.complete || missing.some(r => r.verify.length) ? 'Needs verification' : missing.length !== results.length || missing.some(r => r.partial.length) ? 'Partial' : 'No equivalent';
    const gap = plan.complete && missing.some(r => !r.partial.length && !r.verify.length);
    if (!details) return {
      status,
      gap
    };
    const lines = results.map((r, i) => ({
      label: plan.slots[i].label,
      mechanism: plan.slots[i].mechanism,
      match: r.covered.length ? 'Covered' : r.verify.length || !plan.complete ? 'Needs verification' : r.partial.length ? 'Narrower scope' : 'No equivalent',
      text: r.covered.length ? r.covered.join(', ') : [r.partial.length ? 'Narrower scope · ' + r.partial.join(', ') : '', r.verify.length ? 'Verify · ' + r.verify.join(', ') : '', !plan.complete ? 'Incomplete policy inventory' : ''].filter(Boolean).join(' / ') || 'No matching requirement found'
    }));
    return {
      status,
      lines,
      policies,
      gap
    };
  }
  function review(user, dir, inventory, p, plan, details = false) {
    const person = CaUsers.identity(user, dir, inventory.label);
    const {
      status,
      note
    } = person.match(p);
    const other = status === 'Excluded' ? compare(plan, person, details) : null;
    return {
      user,
      status,
      note,
      other
    };
  }
  return {
    plan,
    compare,
    review,
    grants,
    legacyGrant
  };
})();
function CaOtherPolicies({
  other,
  inventory,
  navigate
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "ca-other"
  }, /*#__PURE__*/React.createElement(CaTag, null, other.status), other.summary && /*#__PURE__*/React.createElement("p", null, other.summary), other.lines?.map(({
    label,
    text
  }, i) => /*#__PURE__*/React.createElement("div", {
    key: i
  }, /*#__PURE__*/React.createElement("b", null, label), " · ", text)), !!other.policies.length && /*#__PURE__*/React.createElement("details", {
    className: "ca-help"
  }, /*#__PURE__*/React.createElement("summary", null, "Compare ", other.policies.length, " ", other.policies.length === 1 ? 'policy' : 'policies'), other.policies.map(({
    p,
    note,
    status
  }) => /*#__PURE__*/React.createElement(CaPolicy, {
    key: p.id,
    p,
    note,
    status,
    inventory,
    navigate,
    assignment: true
  }))));
}
function useCaDirectoryScan(dir, review) {
  const [rows, setRows] = useState(null);
  const [progress, setProgress] = useState(0);
  useEffect(() => {
    // Yield between chunks on large directories. Store only the verdict per
    // account and expand the evidence for the current page on demand.
    const list = [];
    let timer;
    function scan() {
      const end = Math.min(list.length + 500, dir.users.length);
      for (let i = list.length; i < end; i++) {
        const user = dir.users[i];
        list.push({
          user,
          ...review(user)
        });
      }
      if (end === dir.users.length) setRows(list);else {
        setProgress(end);
        timer = setTimeout(scan, 0);
      }
    }
    scan();
    return () => clearTimeout(timer);
  }, [dir, review]);
  return {
    rows,
    progress
  };
}

// Keep the chosen policy, scenario, search and result filters when the
// account scope changes. The previous page or person can fall out of scope.
function useCaReviewList(dir, review, accountScope) {
  const {
    rows: all,
    progress
  } = useCaDirectoryScan(dir, review);
  const {
    rows
  } = useCaAccountScope(all, accountScope);
  const [page, setPage] = useState(0);
  const [user, inspect] = useState(null);
  useLayoutEffect(() => {
    setPage(0);
    inspect(current => current && caInScope(current, accountScope) ? current : null);
  }, [accountScope]);
  return {
    rows,
    progress,
    page,
    setPage,
    user,
    inspect
  };
}
function CaAudienceResults({
  p,
  dir,
  inventory,
  navigate,
  excluded,
  accountScope
}) {
  const [filter, setFilter] = useState(excluded ? 'Excluded' : '');
  const [coverage, setCoverage] = useState('');
  const [query, search] = useState('');
  const plan = useMemo(() => CaPolicyAudience.plan(p, inventory), [p, inventory]);
  const review = useCallback(user => {
    const {
      status,
      other
    } = CaPolicyAudience.review(user, dir, inventory, p, plan);
    return {
      status,
      coverage: other?.status
    };
  }, [dir, inventory, p, plan]);
  const {
    rows,
    progress,
    page,
    setPage,
    user,
    inspect
  } = useCaReviewList(dir, review, accountScope);
  const statuses = ['In scope', 'Excluded', 'Needs verification', 'Not targeted'];
  const outcomes = ['Covered', 'Partial', 'No equivalent', 'Needs verification'];
  const counts = useMemo(() => {
    const byStatus = new Map(),
      alternatives = new Map();
    for (const row of rows || []) {
      byStatus.set(row.status, (byStatus.get(row.status) || 0) + 1);
      if (row.coverage) alternatives.set(row.coverage, (alternatives.get(row.coverage) || 0) + 1);
    }
    return {
      byStatus,
      alternatives
    };
  }, [rows]);
  const filtered = useMemo(() => {
    if (!rows) return [];
    const q = query.trim().toLowerCase();
    const list = rows.filter(row => (!filter || row.status === filter) && (!coverage || row.coverage === coverage) && (!q || CaUsers.search(row.user, q)));
    if (!filter) {
      const order = ['Excluded', 'Needs verification', 'In scope', 'Not targeted'];
      list.sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status));
    }
    return list;
  }, [rows, filter, coverage, query]);
  const size = 20,
    first = page * size;
  const visible = useMemo(() => filtered.slice(first, first + size).map(row => CaPolicyAudience.review(row.user, dir, inventory, p, plan, true)), [filtered, first, dir, inventory, p, plan]);
  if (!rows) return /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Checking assignments · ", progress.toLocaleString(), " of ", dir.users.length.toLocaleString(), " users");
  if (user) return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect(null)
  }, "← Back to users for ", p.name), /*#__PURE__*/React.createElement(CaUserReview, {
    user,
    dir,
    inventory,
    navigate,
    preview: false
  }));
  function change(status, other = '') {
    setFilter(status);
    setCoverage(other);
    setPage(0);
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-audience"
  }, /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "Filter policy users"
  }, ['', ...statuses].map(status => /*#__PURE__*/React.createElement("button", {
    key: status,
    "aria-pressed": filter === status,
    onClick: () => change(status)
  }, status || 'All users', " · ", (status ? counts.byStatus.get(status) || 0 : rows.length).toLocaleString()))), (!!counts.byStatus.get('Excluded') || !!coverage) && /*#__PURE__*/React.createElement("div", {
    className: "ca-breakdown"
  }, /*#__PURE__*/React.createElement("b", null, "Other coverage for excluded users"), /*#__PURE__*/React.createElement("div", {
    className: "flex",
    role: "group",
    "aria-label": "Filter other coverage"
  }, outcomes.map(status => /*#__PURE__*/React.createElement("button", {
    className: "btn",
    key: status,
    "aria-pressed": coverage === status,
    onClick: () => change('Excluded', coverage === status ? '' : status)
  }, status, " · ", (counts.alternatives.get(status) || 0).toLocaleString())))), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Search users", /*#__PURE__*/React.createElement("input", {
    type: "search",
    placeholder: "Name, sign-in address or object ID",
    value: query,
    autoComplete: "off",
    spellCheck: "false",
    onChange: e => {
      search(e.target.value);
      setPage(0);
    }
  })), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      search('');
      change('');
    }
  }, "Reset filters")), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, filtered.length > size && (first + 1).toLocaleString() + '–' + (first + visible.length).toLocaleString() + ' of ', filtered.length.toLocaleString(), " ", filtered.length === 1 ? 'user' : 'users'), filtered.length > size && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => setPage(page - 1)
  }, "Previous"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: first + size >= filtered.length,
    onClick: () => setPage(page + 1)
  }, "Next"))), visible.length ? /*#__PURE__*/React.createElement("div", {
    className: "ca-roster"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-roster-head"
  }, /*#__PURE__*/React.createElement("b", null, "User"), /*#__PURE__*/React.createElement("b", null, "Assignment and reason"), /*#__PURE__*/React.createElement("b", null, "Other coverage for exclusions")), visible.map(({
    user: u,
    status,
    note,
    other
  }) => /*#__PURE__*/React.createElement("article", {
    key: u.id
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect(u)
  }, u.name || u.upn || u.id, " →"), /*#__PURE__*/React.createElement("small", null, u.upn || u.id), /*#__PURE__*/React.createElement(CaAccountTags, {
    user: u
  })), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement(CaTag, {
    kind: p.enabled ? 'assignment' : 'projected'
  }, status), /*#__PURE__*/React.createElement("p", null, note)), other ? /*#__PURE__*/React.createElement(CaOtherPolicies, {
    other,
    inventory,
    navigate
  }) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, status === 'Needs verification' ? 'Verify assignment first' : '—')))) : /*#__PURE__*/React.createElement("p", null, "No users match these filters."));
}
function CaByPolicy({
  dir,
  inventory,
  navigate,
  initial,
  simulateChange,
  accountScope
}) {
  const {
    policies
  } = inventory;
  const [id, select] = useState(() => initial?.policyId || policies.find(p => p.enabled && p.excluded.some(e => ['Users', 'Groups', 'Roles', 'Guests'].includes(e.kind)))?.id || policies.find(p => p.enabled)?.id || policies[0].id);
  const p = policies.find(item => item.id === id) || policies[0];
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "ca-results card ca-policy-select"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement(CaSelect, {
    title: "Choose a policy",
    value: p.id,
    change: select,
    options: policies.map(q => [q.id, q.name + ' · ' + CaAnalysis.states[q.state] + ' · #' + (q.index + 1)])
  })), /*#__PURE__*/React.createElement(CaPolicy, {
    p,
    inventory,
    navigate,
    note: [CaAnalysis.all(p.d.includeApps) ? 'All apps' : p.d.includeApps.map(inventory.label).join(', '), p.clientList.map(c => CaAnalysis.clients[c]).join(', ')].filter(Boolean).join(' · ')
  }), !p.enabled && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Assignment preview only. This policy is ", p.preview ? 'report-only' : 'disabled', " and does not enforce access."), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("p", null, "In scope means the user matches the identity assignment. Sign-in conditions still apply."), p.enabled && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => simulateChange(p.id)
  }, "Simulate a change →")), /*#__PURE__*/React.createElement("details", {
    className: "ca-help"
  }, /*#__PURE__*/React.createElement("summary", null, "How other coverage is checked"), /*#__PURE__*/React.createElement("p", null, "For each excluded user, the report checks whether other enabled policies require the same controls for the same clients and scope. Each control and client needs a match across the full scope. Separate policies can cover different clients or controls."), /*#__PURE__*/React.createElement("p", null, "Partial means a control, client or part of the scope is missing. No equivalent means no matching requirement was found. Report-only, disabled, optional and separately excluded grants do not count. Needs verification flags unresolved assignments, settings or missing evidence."), /*#__PURE__*/React.createElement("p", null, "Comparisons use recorded app IDs. They do not combine narrower app or network scopes, expand app suites or predict a specific sign-in. Turn on ", /*#__PURE__*/React.createElement("b", null, "Include disabled accounts"), " to review their assignments before reactivation."))), /*#__PURE__*/React.createElement(CaAudienceResults, {
    key: p.id,
    dir,
    inventory,
    navigate,
    p,
    accountScope,
    excluded: initial?.excluded && initial.policyId === p.id
  }));
}

// A simulation changes one policy in memory. The only possible difference is
// the scope that loses or gains that policy. Compare each requirement there
// against the unchanged policies using the same rules as the policy audience.
const CaSimulationModel = (() => {
  const identityKinds = ['Users', 'Groups', 'Roles', 'Guests'];
  function describe(ex, label) {
    return ex.kind.replace(/s$/, '') + ' · ' + label(ex.id);
  }
  function prepare(p, ex, inventory) {
    const removing = !!ex;
    const identity = removing && identityKinds.includes(ex.kind);
    const changed = removing ? {
      ...p,
      excluded: p.excluded.filter(item => item !== ex)
    } : null;
    let target = changed || p,
      check = '',
      outside = false;
    const scope = removing ? describe(ex, inventory.label) : 'Entire policy';
    // For a resource or condition change, compare only the newly added
    // slice. Never credit a policy covering unrelated apps or platforms.
    if (removing && !identity) {
      const d = p.d,
        {
          all,
          has
        } = CaAnalysis;
      const field = ex.kind === 'Apps' ? 'includeApps' : ex.kind.toLowerCase();
      const include = d[field],
        exclude = 'exclude' + ex.kind;
      const other = d[exclude].filter(id => id.toLowerCase() !== ex.id.toLowerCase());
      const scoped = include.length && !all(include) && !has(include, ex.id);
      if (ex.kind === 'Platforms' && scoped) outside = true;
      if (ex.kind === 'Apps' && (scoped || other.length && !other.every(id => /^[a-f0-9-]{36}$/i.test(id)))) check = 'Verify resource and app suite membership in Entra.';
      if (ex.kind === 'Locations' && (scoped || other.length)) check = 'Named locations may overlap. Verify which networks remain excluded.';
      target = {
        ...changed,
        d: {
          ...d,
          [field]: [ex.id],
          [exclude]: []
        }
      };
    }
    const plan = CaPolicyAudience.plan(target, inventory, {
      legacyEffects: true
    });
    const action = removing ? 'Gains coverage' : 'Loses coverage';
    const retained = removing ? 'Already covered' : 'Still covered';
    const review = 'Needs verification',
      same = 'No change';
    function evaluate(person, details) {
      const before = person.match(p);
      const after = identity ? person.match(changed) : before;
      const unchanged = note => ({
        status: same,
        note,
        changed: false
      });
      const uncertain = note => ({
        status: review,
        note,
        changed: false
      });
      if (before.status === 'Not targeted') return unchanged(before.note);
      if (outside) return unchanged('This platform is outside the policy’s included platforms.');
      if (identity) {
        const removed = person.evaluate([ex]);
        if (!removed.yes.length && !removed.pending.length) return unchanged('This exclusion does not match the user. ' + before.note);
        if (after.status === 'Excluded') return unchanged('Still excluded. ' + after.note);
        if (after.status === 'Not targeted') return unchanged(after.note);
        if (before.status === 'Needs verification' || after.status === 'Needs verification') return uncertain(before.status === 'Needs verification' ? before.note : after.note);
        if (before.status !== 'Excluded' || after.status !== 'In scope') return unchanged(before.note);
      } else if (before.status === 'Excluded') return unchanged(before.note);else if (before.status === 'Needs verification') return uncertain(before.note);
      if (check) return uncertain(check);
      const other = CaPolicyAudience.compare(plan, person, details);
      // Several individually narrower policies might together cover the
      // entire slice. Count a gain/loss only when a requirement has no match.
      const status = other.status === 'Covered' ? retained : other.gap ? action : review;
      const note = identity ? before.note + '. After removal · ' + after.note : before.note + (removing ? '. Newly included for ' + scope : '. This policy would stop enforcing its controls.');
      return {
        status,
        note,
        changed: true,
        other
      };
    }
    return {
      removing,
      action,
      retained,
      review,
      same,
      plan,
      evaluate
    };
  }
  return {
    prepare,
    describe
  };
})();
function CaImpactEvidence({
  row,
  scenario,
  p,
  inventory,
  navigate
}) {
  const {
    other
  } = row;
  if (!other) return null;
  if (other.summary) return /*#__PURE__*/React.createElement("p", null, other.summary);
  const lostOrGained = other.lines.filter(line => line.match === 'No equivalent');
  const original = scenario.removing ? 'After' : 'Before';
  function cell(line, side) {
    if (side === original) return /*#__PURE__*/React.createElement("span", null, p.name, line.mechanism && ' (' + line.mechanism + ')', line.match === 'Covered' && /*#__PURE__*/React.createElement("small", null, "Also covered by ", line.text));
    return /*#__PURE__*/React.createElement("span", {
      className: line.match === 'No equivalent' ? 'ca-missing' : ''
    }, line.text);
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, lostOrGained.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "ca-impact-controls"
  }, lostOrGained.map(({
    label
  }, i) => /*#__PURE__*/React.createElement("span", {
    key: i
  }, scenario.removing ? 'Added' : 'Removed', " · ", label))), row.status === scenario.retained && /*#__PURE__*/React.createElement("p", null, "Coverage retained through ", [...new Set(other.lines.map(line => line.text))].join(' · ')), row.status === scenario.review && /*#__PURE__*/React.createElement("p", null, "Check the assignment or narrower scope before assuming coverage changes."), /*#__PURE__*/React.createElement("details", {
    className: "ca-help ca-impact-detail"
  }, /*#__PURE__*/React.createElement("summary", null, "Compare before and after"), /*#__PURE__*/React.createElement("div", {
    className: "ca-diff"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-diff-head"
  }, /*#__PURE__*/React.createElement("b", null, "Requirement and client"), /*#__PURE__*/React.createElement("b", null, "Before"), /*#__PURE__*/React.createElement("b", null, "After")), other.lines.map((line, i) => /*#__PURE__*/React.createElement("div", {
    key: i
  }, /*#__PURE__*/React.createElement("b", null, line.label), cell(line, 'Before'), cell(line, 'After')))), !!other.policies.length && /*#__PURE__*/React.createElement("div", {
    className: "ca-results"
  }, /*#__PURE__*/React.createElement("h3", null, "Other policies considered"), other.policies.map(({
    p: q,
    note,
    status
  }) => /*#__PURE__*/React.createElement(CaPolicy, {
    key: q.id,
    p: q,
    note,
    status,
    inventory,
    navigate,
    assignment: true
  })))));
}
function CaImpactResults({
  p,
  ex,
  dir,
  inventory,
  navigate,
  accountScope
}) {
  const scenario = useMemo(() => CaSimulationModel.prepare(p, ex, inventory), [p, ex, inventory]);
  const {
    action,
    retained,
    review,
    same
  } = scenario;
  const evaluate = useCallback((user, details) => scenario.evaluate(CaUsers.identity(user, dir, inventory.label), details), [scenario, dir, inventory]);
  const scan = useCallback(user => {
    const {
      status,
      changed
    } = evaluate(user, false);
    return {
      status,
      changed
    };
  }, [evaluate]);
  const {
    rows,
    progress,
    page,
    setPage: go,
    user,
    inspect
  } = useCaReviewList(dir, scan, accountScope);
  const [filter, select] = useState('');
  const [query, search] = useState('');
  const groups = useMemo(() => {
    if (!rows) return null;
    const grouped = new Map([action, review, retained, same].map(key => [key, []]));
    for (const row of rows) grouped.get(row.status).push(row);
    return grouped;
  }, [rows, action, review, retained, same]);
  const filtered = useMemo(() => {
    if (!groups) return [];
    const list = filter ? groups.get(filter) : [...groups.values()].flat();
    const q = query.trim().toLowerCase();
    return q ? list.filter(r => CaUsers.search(r.user, q)) : list;
  }, [groups, filter, query]);
  const first = page * 20;
  const visible = useMemo(() => filtered.slice(first, first + 20).map(({
    user
  }) => ({
    user,
    ...evaluate(user, true)
  })), [filtered, first, evaluate]);
  if (!rows) return /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "Comparing coverage · ", progress.toLocaleString(), " of ", dir.users.length.toLocaleString(), " users");
  if (user) return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect(null)
  }, "← Back to simulated changes"), /*#__PURE__*/React.createElement("p", null, "Recorded assignments before the simulated change"), /*#__PURE__*/React.createElement(CaUserReview, {
    user,
    dir,
    inventory,
    navigate,
    preview: false
  }));
  const affected = rows.filter(r => r.changed);
  const disabled = affected.filter(r => r.user.enabled === 'False').length;
  const targetUser = ex?.kind === 'Users' && dir.users.find(u => u.id === ex.id.toLowerCase());
  const count = n => n.toLocaleString() + (n === 1 ? ' user' : ' users');
  return /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-impact"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("h2", null, "Coverage impact"), /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, count(rows.length), " checked")), /*#__PURE__*/React.createElement(CaHiddenAccount, {
    user: targetUser,
    accountScope: accountScope,
    exclusion: true
  }), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("b", null, count(affected.length)), " would", scenario.removing ? ' enter this policy’s scope' : ' leave this policy’s scope', " for the modeled sign-ins.", disabled > 0 && ' Includes ' + ReportAssessment.count(disabled, 'disabled account') + ' shown as if reactivated.', ' ', "Select a result below to see the users and compare their requirements."), scenario.plan.slots?.some(slot => slot.basic) && /*#__PURE__*/React.createElement("p", {
    className: "ca-legacy-note"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "ban",
    size: 17
  }), /*#__PURE__*/React.createElement("span", null, "For legacy clients, the preview models basic authentication. An explicit block or a mandatory MFA or device check can keep it blocked.")), /*#__PURE__*/React.createElement("div", {
    className: "ca-impact-stats",
    role: "group",
    "aria-label": "Filter by coverage impact"
  }, [...groups].map(([key, list]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "data-impact": key,
    "aria-pressed": filter === key,
    onClick: () => {
      select(filter === key ? '' : key);
      go(0);
    }
  }, /*#__PURE__*/React.createElement("strong", null, list.length.toLocaleString()), /*#__PURE__*/React.createElement("span", null, key)))), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Search users", /*#__PURE__*/React.createElement("input", {
    type: "search",
    placeholder: "Name, sign-in address or object ID",
    value: query,
    autoComplete: "off",
    spellCheck: "false",
    onChange: e => {
      search(e.target.value);
      go(0);
    }
  })), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      select('');
      search('');
      go(0);
    }
  }, "Show all users")), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, filtered.length > 20 && (first + 1).toLocaleString() + '–' + (first + visible.length).toLocaleString() + ' of ', count(filtered.length)), filtered.length > 20 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => go(page - 1)
  }, "Previous"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: first + 20 >= filtered.length,
    onClick: () => go(page + 1)
  }, "Next"))), !visible.length && /*#__PURE__*/React.createElement("p", null, "No users match the current filters."), visible.map(row => /*#__PURE__*/React.createElement("article", {
    className: "ca-impact-row",
    key: row.user.id
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect(row.user)
  }, row.user.name || row.user.upn || row.user.id, " →"), /*#__PURE__*/React.createElement("small", null, row.user.upn || row.user.id), /*#__PURE__*/React.createElement(CaAccountTags, {
    user: row.user
  })), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement(CaTag, null, row.status), /*#__PURE__*/React.createElement("p", null, row.note), /*#__PURE__*/React.createElement(CaImpactEvidence, {
    row,
    scenario,
    p,
    inventory,
    navigate
  })))));
}
function CaSimulation({
  dir,
  inventory,
  initial,
  navigate,
  showAudience,
  accountScope
}) {
  const enabled = inventory.policies.filter(p => p.enabled);
  const [id, select] = useState(initial?.policyId || enabled.find(p => p.excluded.length)?.id || enabled[0]?.id);
  const [index, remove] = useState(initial?.index ?? -1);
  const p = enabled.find(q => q.id === id);
  if (!p) return /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "There are no enabled policies available for this simulation.");
  const ex = p.excluded[index];
  const name = entry => CaSimulationModel.describe(entry, inventory.label);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-simulation"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("h2", null, "Simulate a change"), /*#__PURE__*/React.createElement("span", {
    className: "ca-local"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "lock",
    size: 16
  }), " Local preview only")), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement(CaSelect, {
    title: "Enabled policy",
    value: p.id,
    options: enabled.map(q => [q.id, q.name + ' · #' + (q.index + 1)]),
    change: value => {
      select(value);
      remove(-1);
    }
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Change",
    value: ex ? 'remove' : 'disable',
    change: value => remove(value === 'remove' ? 0 : -1),
    options: [['disable', 'Disable policy'], ...(p.excluded.length ? [['remove', 'Remove an exclusion']] : [])]
  }), ex && /*#__PURE__*/React.createElement(CaSelect, {
    title: "Exclusion to remove",
    value: String(index),
    change: value => remove(Number(value)),
    options: p.excluded.map((entry, i) => [String(i), name(entry) + ' · #' + (i + 1)])
  })), /*#__PURE__*/React.createElement(CaPolicy, {
    key: p.id,
    p,
    inventory,
    navigate,
    note: ex ? 'Preview without ' + name(ex) + (inventory.label(ex.id) === ex.id ? '' : ' · ' + ex.id) : 'Preview with this policy disabled'
  }), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("p", null, "Only this preview changes. Tenant settings, recorded policies and scores stay intact."), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => showAudience(p.id)
  }, "View recorded assignments →")), /*#__PURE__*/React.createElement("details", {
    className: "ca-help"
  }, /*#__PURE__*/React.createElement("summary", null, "What counts as a coverage change?"), /*#__PURE__*/React.createElement("p", null, "Each user is checked against the recorded policy and a copy with one change. Other enabled policies must require the same control for the same client and scope. A gain or loss means at least one requirement has no equivalent. A narrower policy, unreadable membership or unknown condition may need verification."), /*#__PURE__*/React.createElement("p", null, "Changes describe requirements for matching sign-ins. A new block can prevent access. Removing a requirement does not guarantee access. For basic authentication, compare the blocking outcome and inspect which grant causes it. Other client types are compared by requirement."), /*#__PURE__*/React.createElement("p", null, "Verify critical scenarios, including emergency accounts, with ", /*#__PURE__*/React.createElement("a", {
    href: "https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool",
    target: "_blank",
    rel: "noopener noreferrer"
  }, "Entra What If"), " and check current memberships before changing policies."))), /*#__PURE__*/React.createElement(CaImpactResults, {
    key: JSON.stringify([p.id, index]),
    p,
    ex,
    dir,
    inventory,
    navigate,
    accountScope
  }));
}

// Both directions of the review use the same snapshot and assignment rules.
const CaUsers = (() => {
  const guid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
  const fields = ['RecordType', 'ObjectId', 'DisplayName', 'UserPrincipalName', 'UserType', 'AccountEnabled', 'GroupIds', 'RoleIds', 'LookupStatus'];
  const ids = s => s ? [...new Set(s.toLowerCase().split(';'))] : [];
  function directory(src, rows) {
    if (!rows || !fields.every(h => src.headers.includes(h)) || new Set(src.headers).size !== src.headers.length) return null;
    const columns = fields.map(h => src.headers.indexOf(h));
    const inventoryColumn = src.headers.indexOf('RoleInventory');
    const users = [],
      groups = new Map(),
      roles = new Map(),
      seen = new Set();
    for (const row of rows) {
      const [kind, key, name, upn, rawType, enabled, groupIds, roleIds, state] = columns.map(i => row[i] ?? '');
      const id = key.toLowerCase();
      if (!guid.test(id) || seen.has(id) || !['User', 'Group', 'Role'].includes(kind)) return null;
      seen.add(id);
      const complete = state === 'Complete';
      // An empty account state is unknown. Only an explicit false marks a disabled account.
      if (kind === 'User') {
        const value = String(rawType).trim().toLowerCase();
        const type = value === 'member' ? 'Member' : value === 'guest' ? 'Guest' : 'Unknown';
        users.push({
          id,
          name,
          upn,
          type,
          enabled: /^false$/i.test(enabled) ? 'False' : enabled,
          groupIds,
          roleIds,
          complete,
          rolesComplete: row[inventoryColumn] === 'Complete'
        });
      }
      // A partner's group holds roles here, but its members are accounts in the
      // partner's tenant. Nobody in this directory can belong to it.
      const external = state === 'ExternalPrincipal';
      if (kind === 'Group') groups.set(id, {
        name,
        complete: complete || external,
        external
      });
      if (kind === 'Role') roles.set(id, {
        name,
        groups: ids(groupIds),
        complete
      });
    }
    // Index the groups granting a role once. A confirmed grant survives a
    // partial lookup elsewhere. An absent grant needs a complete inventory.
    const roleGroups = new Set();
    let complete = true;
    for (const role of roles.values()) {
      if (!role.complete) complete = false;
      for (const group of role.groups) {
        roleGroups.add(group);
        if (!groups.get(group)?.complete) complete = false;
      }
    }
    for (const user of users) {
      const direct = ids(user.roleIds),
        memberships = ids(user.groupIds);
      const valid = user.complete && [...direct, ...memberships].every(id => guid.test(id));
      const viaGroup = memberships.some(id => roleGroups.has(id));
      user.admin = !valid ? 'Unknown' : direct.length || viaGroup ? 'Admin' : complete && user.rolesComplete ? 'Non-admin' : 'Unknown';
      user.path = viaGroup ? direct.length ? 'direct and group' : 'via group' : 'direct';
    }
    users.sort((a, b) => (a.name || a.upn || a.id).localeCompare(b.name || b.upn || b.id));
    return {
      users,
      groups,
      roles
    };
  }

  // A policy can list thousands of direct IDs. Index them once so reversing
  // the review does not scan every direct assignment for every account.
  const targetIndex = new WeakMap();
  function index(targets) {
    if (!targetIndex.has(targets)) {
      const users = new Set(),
        others = [];
      for (const ref of targets) {
        if (ref.kind === 'Users' && guid.test(ref.id)) users.add(ref.id.toLowerCase());else if (['Users', 'Groups', 'Roles', 'Guests'].includes(ref.kind)) others.push(ref);
      }
      targetIndex.set(targets, {
        users,
        others
      });
    }
    return targetIndex.get(targets);
  }
  function identity(user, dir, label) {
    const groupIds = ids(user.groupIds),
      roleIds = ids(user.roleIds);
    const valid = user.complete && [...groupIds, ...roleIds].every(id => guid.test(id));
    const groupName = id => dir.groups.get(id)?.name || label(id);
    const roles = new Map();
    function resolveRole(id) {
      if (roles.has(id)) return roles.get(id);
      const role = dir.roles.get(id);
      const paths = roleIds.includes(id) ? ['direct assignment'] : [];
      const pendingGroups = [];
      for (const group of role?.groups || []) {
        if (groupIds.includes(group)) paths.push('via ' + groupName(group));else if (!dir.groups.get(group)?.complete) pendingGroups.push(groupName(group));
      }
      roles.set(id, {
        unknown: !role?.complete || pendingGroups.length > 0,
        pendingGroups,
        reason: paths.length ? (role?.name || label(id)) + ' (' + paths.join(', ') + ')' : ''
      });
      return roles.get(id);
    }
    function evaluate(targets) {
      const yes = [],
        pending = [],
        no = [];
      const {
        users,
        others
      } = index(targets);
      if (users.has(user.id)) yes.push('Direct user assignment');else if (users.size) no.push('the listed users');
      for (const ref of others) {
        const id = ref.id.toLowerCase();
        if (ref.kind === 'Users') {
          if (id === 'all') yes.push('All users');else if (id !== 'none') pending.push('unrecognized user target ' + ref.id);
        } else if (ref.kind === 'Groups') {
          const reason = 'Group · ' + groupName(id);
          if (valid && groupIds.includes(id)) yes.push(reason);else if (!valid || !dir.groups.get(id)?.complete) pending.push(reason);else no.push(reason);
        } else if (ref.kind === 'Roles') {
          const role = resolveRole(id);
          if (valid && role?.reason) yes.push('Role · ' + role.reason);else if (!valid || !role || role.unknown) pending.push('Role · ' + label(id) + (role?.pendingGroups.length ? ' (check membership in ' + role.pendingGroups.join(', ') + ')' : ''));else no.push('Role · ' + label(id));
        } else if (ref.kind === 'Guests') {
          // UserType alone cannot resolve B2B member, home tenant or external subtype.
          pending.push('guest or external user criteria');
        }
      }
      return {
        yes,
        pending,
        no: [...new Set(no)]
      };
    }
    function match(p) {
      const inc = evaluate(p.included),
        ex = evaluate(p.excluded);
      const notes = [];
      if (inc.yes.length) notes.push('Included by ' + inc.yes.join(' + '));else if (inc.pending.length) notes.push('Verify inclusion by ' + inc.pending.join(', '));else notes.push(inc.no.length ? 'Outside the assigned audience · ' + inc.no.join(', ') : 'No user assignment');
      if (ex.yes.length) notes.push('Excluded by ' + ex.yes.join(' + '));else if (ex.pending.length && (inc.yes.length || inc.pending.length)) notes.push('Verify exclusion by ' + ex.pending.join(', '));
      const status = ex.yes.length ? 'Excluded' : !inc.yes.length && !inc.pending.length ? 'Not targeted' : !inc.yes.length || ex.pending.length ? 'Needs verification' : 'In scope';
      return {
        status,
        note: notes.join('. ')
      };
    }
    return {
      match,
      evaluate,
      valid,
      groups: () => valid ? groupIds.map(groupName) : [],
      roles: () => valid ? [...new Set([...dir.roles.keys(), ...roleIds])].map(id => resolveRole(id).reason).filter(Boolean) : []
    };
  }
  function analyze(user, dir, {
    policies,
    label
  }) {
    const person = identity(user, dir, label);
    return {
      matches: new Map(policies.map(p => [p.id, person.match(p)])),
      groups: person.groups(),
      roles: person.roles(),
      valid: person.valid
    };
  }
  const search = (u, q) => u.id.includes(q) || u.upn.toLowerCase().includes(q) || u.name.toLowerCase().includes(q);
  return {
    directory,
    identity,
    analyze,
    search
  };
})();

// Directory type is a report filter. It cannot resolve a policy's external
// tenant or guest subtype criteria, which still require verification.
const caDefaultScope = {
  type: 'Both',
  admin: 'Both',
  includeDisabled: false
};
const caMatchesType = (user, scope) => scope.type === 'Both' || user.type === scope.type;
const caMatchesAdmin = (user, scope) => scope.admin === 'Both' || user.admin === scope.admin;
const caInScope = (user, scope) => caMatchesType(user, scope) && caMatchesAdmin(user, scope) && (scope.includeDisabled || user.enabled !== 'False');
function useCaAccountScope(items, scope) {
  return useMemo(() => {
    let disabled = 0,
      unknown = 0,
      otherType = 0,
      otherAdmin = 0,
      unverified = 0;
    const rows = items?.filter(item => {
      const user = item.user ?? item;
      const counted = scope.includeDisabled || user.enabled !== 'False';
      if (user.type === 'Unknown' && counted && caMatchesAdmin(user, scope)) unknown++;
      if (!caMatchesType(user, scope)) {
        otherType++;
        return false;
      }
      if (user.admin === 'Unknown' && counted) unverified++;
      if (!caMatchesAdmin(user, scope)) {
        otherAdmin++;
        return false;
      }
      if (user.enabled === 'False') disabled++;
      return counted;
    });
    const accountNote = (disabled ? ReportAssessment.count(disabled, 'disabled account') + (scope.includeDisabled ? ' included. ' : ' omitted. ') : '') + (unknown ? ReportAssessment.count(unknown, 'account') + ' with unknown type ' + (scope.type === 'Both' ? 'included. ' : 'omitted. ') : '') + (unverified ? ReportAssessment.count(unverified, 'account') + ' with unverified admin status ' + (scope.admin === 'Both' ? 'included. ' : 'omitted. ') : '');
    return {
      rows,
      disabled,
      otherType,
      otherAdmin,
      unverified,
      accountNote
    };
  }, [items, scope]);
}
function CaSwitch({
  className,
  checked,
  change,
  children
}) {
  return /*#__PURE__*/React.createElement("label", {
    className: 'ca-switch ' + className
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: checked,
    onChange: e => change(e.target.checked)
  }), children);
}
function CaAccountFilters({
  accountScope,
  setAccountScope,
  previewSwitch,
  count,
  total,
  children
}) {
  function options(key, title, icon, choices) {
    return /*#__PURE__*/React.createElement("div", {
      className: "ca-filter-group"
    }, /*#__PURE__*/React.createElement("b", null, /*#__PURE__*/React.createElement(ShellIcon, {
      name: icon,
      size: 16
    }), title), /*#__PURE__*/React.createElement("div", {
      className: 'ca-segments ' + (key === 'type' ? 'ca-account-types' : 'ca-admin-types'),
      role: "group",
      "aria-label": title
    }, [...choices, ['Both', 'Both']].map(([value, text]) => /*#__PURE__*/React.createElement("button", {
      type: "button",
      key: value,
      "aria-pressed": accountScope[key] === value,
      onClick: () => {
        if (value !== accountScope[key]) setAccountScope({
          ...accountScope,
          [key]: value
        });
      }
    }, text))));
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "card ca-coverage-context"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-filter-bar"
  }, options('type', 'Account type', 'groups', [['Member', 'Members only'], ['Guest', 'Guests only']]), options('admin', 'Admin status', 'shield', [['Admin', 'Admins only'], ['Non-admin', 'Non-admins only']]), /*#__PURE__*/React.createElement("div", {
    className: "ca-switches"
  }, previewSwitch, /*#__PURE__*/React.createElement(CaSwitch, {
    className: "ca-include-disabled",
    checked: accountScope.includeDisabled,
    change: includeDisabled => setAccountScope({
      ...accountScope,
      includeDisabled
    })
  }, "Include disabled accounts"))), /*#__PURE__*/React.createElement("div", {
    className: "ca-filter-note"
  }, /*#__PURE__*/React.createElement("p", {
    className: "ca-context",
    role: "status"
  }, /*#__PURE__*/React.createElement("b", null, count.toLocaleString(), " of ", total.toLocaleString(), " directory accounts"), children && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", children)), /*#__PURE__*/React.createElement("p", null, "Admins hold an active tenant-wide role directly or through a group.")));
}
function CaAccountTags({
  user
}) {
  return /*#__PURE__*/React.createElement(React.Fragment, null, user.admin === 'Admin' && /*#__PURE__*/React.createElement(CaTag, null, 'Admin · ' + user.path), user.admin === 'Unknown' && /*#__PURE__*/React.createElement(CaTag, null, "Admin status unknown"), user.type !== 'Member' && /*#__PURE__*/React.createElement(CaTag, null, user.type === 'Guest' ? 'Guest' : 'Type unknown'), user.enabled === 'False' && /*#__PURE__*/React.createElement(CaTag, null, "Account disabled"));
}
function CaHiddenAccount({
  user,
  accountScope,
  exclusion = false
}) {
  if (!user || caInScope(user, accountScope)) return null;
  const wrongType = !caMatchesType(user, accountScope);
  const wrongAdmin = !caMatchesAdmin(user, accountScope);
  const disabled = user.enabled === 'False' && !accountScope.includeDisabled;
  const type = user.type === 'Unknown' ? 'has an unknown account type' : 'is a ' + user.type.toLowerCase();
  if (wrongAdmin) return /*#__PURE__*/React.createElement("p", {
    role: "status",
    className: "shell-warning"
  }, "The ", exclusion ? 'excluded' : 'selected', " account ", user.admin === 'Unknown' ? 'has unverified admin status' : user.admin === 'Admin' ? 'holds an active directory role' : 'has no active tenant-wide directory role', ". Choose ", /*#__PURE__*/React.createElement("b", null, "Both"), " under Admin status", wrongType && ' and Account type', disabled && /*#__PURE__*/React.createElement(React.Fragment, null, " and turn on ", /*#__PURE__*/React.createElement("b", null, "Include disabled accounts")), " to review it.");
  return /*#__PURE__*/React.createElement("p", {
    role: "status",
    className: "shell-warning"
  }, "The ", exclusion ? 'excluded' : 'selected', " account ", wrongType ? type + (disabled ? ' and is disabled' : '') : 'is disabled', ".", wrongType ? /*#__PURE__*/React.createElement(React.Fragment, null, " Choose ", /*#__PURE__*/React.createElement("b", null, "Both"), " under Account type", disabled && /*#__PURE__*/React.createElement(React.Fragment, null, " and turn on ", /*#__PURE__*/React.createElement("b", null, "Include disabled accounts")), " to review it.") : /*#__PURE__*/React.createElement(React.Fragment, null, " Turn on ", /*#__PURE__*/React.createElement("b", null, "Include disabled accounts"), " to review it."));
}
function CaUserPicker({
  users,
  choose,
  missing,
  selected,
  accountScope
}) {
  const [query, search] = useState('');
  const [limit, more] = useState(8);
  const results = useMemo(() => {
    const q = query.trim().toLowerCase();
    return q ? users.filter(u => CaUsers.search(u, q)) : users;
  }, [users, query]);
  return /*#__PURE__*/React.createElement("section", {
    className: "ca-results card"
  }, /*#__PURE__*/React.createElement("h2", null, "Choose a user"), missing && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, "The excluded account was not found in this directory snapshot."), /*#__PURE__*/React.createElement(CaHiddenAccount, {
    user: selected,
    accountScope: accountScope
  }), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Search by name, sign-in address or object ID", /*#__PURE__*/React.createElement("input", {
    type: "search",
    autoComplete: "off",
    spellCheck: "false",
    value: query,
    onChange: e => {
      search(e.target.value);
      more(8);
    }
  })), /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, results.length.toLocaleString(), " of ", users.length.toLocaleString(), " ", users.length === 1 ? 'user' : 'users')), /*#__PURE__*/React.createElement("div", {
    className: "ca-people"
  }, results.slice(0, limit).map(u => /*#__PURE__*/React.createElement("button", {
    className: "btn",
    key: u.id,
    onClick: () => choose(u.id)
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("b", null, u.name || u.upn || u.id), /*#__PURE__*/React.createElement("small", null, u.upn || u.id)), /*#__PURE__*/React.createElement(CaAccountTags, {
    user: u
  }), /*#__PURE__*/React.createElement("span", {
    "aria-hidden": "true"
  }, "→")))), !results.length && /*#__PURE__*/React.createElement("p", null, "No users match the current filters."), results.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 20)
  }, "Show 20 more"));
}
function CaUserReview({
  user,
  dir,
  inventory,
  navigate,
  preview,
  choose,
  showAudience
}) {
  const heading = useRef(null);
  useEffect(() => {
    heading.current?.focus();
  }, []);
  const [filter, setFilter] = useState('');
  const [matrix, showMatrix] = useState(false);
  const {
    matches,
    groups,
    roles,
    valid
  } = useMemo(() => CaUsers.analyze(user, dir, inventory), [user, dir, inventory]);
  const enabled = inventory.policies.filter(p => p.enabled || preview && p.preview);
  const statuses = ['In scope', 'Excluded', 'Needs verification', 'Not targeted'];
  const byStatus = statuses.map(status => [status, enabled.filter(p => matches.get(p.id).status === status)]);
  const visible = byStatus.filter(([status]) => !filter || filter === status).flatMap(([, items]) => items);
  const other = inventory.policies.filter(p => !p.enabled && !(preview && p.preview));
  const render = p => /*#__PURE__*/React.createElement(CaPolicy, {
    inventory,
    navigate,
    p,
    showAudience,
    ...matches.get(p.id),
    key: p.id,
    assignment: true
  });
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("section", {
    className: "card ca-person ca-results"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-profile"
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "person",
    size: 24
  })), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h2", {
    tabIndex: "-1",
    ref: heading
  }, user.name || user.upn || user.id, " ", user.enabled === 'False' && /*#__PURE__*/React.createElement(CaTag, null, "Account disabled")), /*#__PURE__*/React.createElement("p", null, [user.upn, user.type === 'Unknown' ? 'Type unknown' : user.type].filter(Boolean).join(' · ')))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => showMatrix(!matrix)
  }, matrix ? 'Policy assignments' : 'View control coverage'), choose && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => choose('')
  }, "Change user"))), /*#__PURE__*/React.createElement("div", {
    className: "ca-compare"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("b", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "groups"
  }), " Policy and role groups"), /*#__PURE__*/React.createElement("p", null, groups.join(', ') || 'None confirmed')), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("b", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "shield"
  }), " Active tenant-wide roles"), /*#__PURE__*/React.createElement("p", null, roles.join(', ') || (user.admin === 'Unknown' ? 'Admin status needs verification' : 'None assigned')))), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, "Object ID · ", user.id), user.enabled === 'False' && /*#__PURE__*/React.createElement("p", null, "This account is disabled. Assignments show which policies would target the account if enabled."), !valid && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Membership data is incomplete for this account.")), matrix ? /*#__PURE__*/React.createElement(CaCoverage, {
    inventory,
    preview,
    navigate,
    matches,
    showAudience
  }) : /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-user-policies"
  }, /*#__PURE__*/React.createElement("h2", null, preview ? 'Enabled and report-only policies' : 'Enabled policies'), /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "Filter user assignments"
  }, [['', enabled], ...byStatus].map(([status, items]) => /*#__PURE__*/React.createElement("button", {
    key: status,
    "aria-pressed": filter === status,
    onClick: () => setFilter(status)
  }, status || 'All', " · ", items.length))), visible.map(render), !visible.length && /*#__PURE__*/React.createElement("p", null, "No policies in this selection."), !!other.length && /*#__PURE__*/React.createElement("details", {
    className: "ca-help ca-inactive"
  }, /*#__PURE__*/React.createElement("summary", null, "Not enforcing access · ", other.length, " ", preview ? 'disabled' : 'report-only or disabled'), other.map(render))));
}
function useCaDirectory(model) {
  const src = model && ReportAssessment.sources(model).find(s => s.fileName === '05b-CA-User-Assignments.csv');
  const table = ReportAssessment.tableFor(model, src);
  const dir = useMemo(() => CaUsers.directory(src, table.rows), [src, table.rows]);
  return {
    src,
    table,
    dir
  };
}
function CaDirectoryView({
  model,
  directory,
  accounts,
  refresh,
  inventory,
  navigate,
  preview,
  previewSwitch,
  initial,
  view,
  showAudience,
  simulateChange,
  accountScope,
  setAccountScope
}) {
  const {
    src,
    table,
    dir
  } = directory;
  const [id, choose] = useState(initial?.userId?.toLowerCase() || '');
  const [message, tell] = useState('');
  const {
    rows: users,
    accountNote
  } = accounts;
  const selected = id && dir?.users.find(u => u.id === id);
  const partners = [...(dir?.groups.values() || [])].filter(g => g.external);
  const user = selected && caInScope(selected, accountScope) && selected;
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const rows = await ReportAssessment.verify(src, file);
      ReportAssessment.attached(model).set(src.sourceId, rows);
      tell('Verified the directory snapshot.');
      refresh();
    } catch (err) {
      tell(err.message);
    }
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, message && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), table.local && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      ReportAssessment.attached(model).delete(src.sourceId);
      choose('');
      tell('');
      refresh();
    }
  }, "Detach user CSV"), !dir?.users.length ? /*#__PURE__*/React.createElement("div", {
    className: "card ca-results"
  }, /*#__PURE__*/React.createElement("h2", null, "User assignments unavailable"), src?.canAttach && !table.rows ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", null, "Choose this assessment’s 05b-CA-User-Assignments.csv. The report verifies the original file locally and forgets it on reload."), /*#__PURE__*/React.createElement("label", null, "Choose user CSV ", /*#__PURE__*/React.createElement("input", {
    type: "file",
    accept: ".csv",
    onChange: attach
  }))) : /*#__PURE__*/React.createElement("p", null, "Run a new Identity assessment to collect the user directory and policy-related memberships."), table.error && /*#__PURE__*/React.createElement("p", null, table.error)) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(CaAccountFilters, {
    accountScope,
    setAccountScope,
    previewSwitch,
    count: users.length,
    total: dir.users.length
  }, accountNote), src.status !== 'Complete' && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Partial directory snapshot. Unresolved assignments need verification."), !!partners.length && /*#__PURE__*/React.createElement("p", {
    className: "ca-context ca-partner-groups"
  }, partners.length === 1 ? 'A partner group holds' : partners.length + ' partner groups hold', " directory roles here: ", partners.map(g => g.name || 'unnamed group').join(', '), ". ", partners.length === 1 ? 'Its' : 'Their', " members are accounts in another tenant and are not listed."), view === 'users' && /*#__PURE__*/React.createElement("p", {
    className: "ca-context"
  }, user ? 'In scope means the user matches the assignment. Apps, devices and other sign-in conditions still apply.' : 'Check direct assignments, nested groups and active tenant-wide roles. An exclusion overrides inclusion within the same policy.'), view === 'simulate' ? /*#__PURE__*/React.createElement(CaSimulation, {
    dir,
    inventory,
    navigate,
    initial,
    showAudience,
    accountScope
  }) : view === 'audience' ? /*#__PURE__*/React.createElement(CaByPolicy, {
    dir,
    inventory,
    navigate,
    initial,
    simulateChange,
    accountScope
  }) : user ? /*#__PURE__*/React.createElement(CaUserReview, {
    user,
    dir,
    inventory,
    navigate,
    preview,
    choose,
    showAudience,
    key: user.id
  }) : /*#__PURE__*/React.createElement(CaUserPicker, {
    users,
    choose,
    selected,
    accountScope,
    missing: !!id && !selected
  })));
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
    SchemaRemoved: 'Removed from registry',
    CheckChanged: 'Checked differently',
    LeftWindow: 'No longer in the log window'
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
  // The note carries the version that changed the check.
  const name = change => change.Note || label(change.ChangeType);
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
    }) => (!route.changeType || change.ChangeType === route.changeType) && (!query || [change.CheckId, change.Setting, change.Section, change.Category, change.PreviousValue, change.CurrentValue, change.PreviousStatus, change.CurrentStatus, change.Note, match?.previousSetting].some(value => text(value).toLowerCase().includes(query))));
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
    return [[...headers, 'Pairing', 'PreviousCheckId', 'PreviousSetting', 'Note'], ...rows.map(({
      change,
      basis,
      match
    }) => [...headers.map(key => change[key]), basis, match?.previousCheckId, match?.previousSetting, change.Note])].map(fields => fields.map(quote).join(',')).join('\r\n');
  }
  return {
    index,
    select,
    text,
    label,
    name,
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
  }, data.trendOptIn ? 'Trends require at least two saved assessments for this tenant.' : 'Trend history was not included. A future report can show trends from saved assessments.');
  const mix = [['pass', 'Pass'], ['warn', 'Warning'], ['fail', 'Fail'], ['review', 'Review'], ['info', 'Info'], ['skipped', 'Skipped'], ['unknown', 'Unknown or not collected'], ['notApplicable', 'Not applicable'], ['notLicensed', 'Not licensed']];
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
  drift,
  model
}) {
  if (model.data.redacted) return /*#__PURE__*/React.createElement("p", null, "Changed check results are left out of this redacted copy.");
  if (!drift) return /*#__PURE__*/React.createElement("p", null, "No comparison baseline was recorded for this assessment.");
  if (drift.unsupported || !Array.isArray(drift.changes)) return /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, drift.unsupported === 'TenantMismatch' ? 'The baseline belongs to another tenant. Comparison was skipped.' : 'This baseline cannot be compared. No history is available.');
  const differently = drift.changes.filter(change => change.ChangeType === 'CheckChanged').length;
  const updated = drift.previousVersion && drift.currentVersion && drift.previousVersion !== drift.currentVersion;
  return /*#__PURE__*/React.createElement("div", {
    className: "change-heading"
  }, /*#__PURE__*/React.createElement("strong", null, drift.mode === 'automatic' ? 'Automatic baseline' : 'Baseline', " · ", drift.label || 'Label unavailable'), /*#__PURE__*/React.createElement("span", null, drift.timestamp || 'Baseline date unavailable'), updated && /*#__PURE__*/React.createElement("p", {
    role: "note"
  }, "This run used version ", drift.currentVersion, " of the assessment tool, the baseline version ", drift.previousVersion, ".", differently === 1 && ' 1 entry comes from a check that works differently now, so it may not be a change in the tenant.', differently > 1 && ' ' + differently + ' entries come from checks that work differently now, so they may not be changes in the tenant.'), (drift.previousRegistryVersion || drift.currentRegistryVersion) && /*#__PURE__*/React.createElement("span", null, "Registry ", drift.previousRegistryVersion || 'unknown', " → ", drift.currentRegistryVersion || 'unknown'), (Array.isArray(drift.sectionsNotCompared) ? drift.sectionsNotCompared : []).map((note, i) => /*#__PURE__*/React.createElement("p", {
    key: i,
    role: "note"
  }, note?.ranIn === 'baseline' ? (note.section || 'A section') + ' was not run this time; ' : (note?.section || 'A section') + ' was not in the baseline; ', Number(note?.checks) || 0, " ", Number(note?.checks) === 1 ? 'check' : 'checks', " not compared.")), drift.incomplete && /*#__PURE__*/React.createElement("p", {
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
  const before = ReportModel.statusLabel(unchanged ? match.previousStatus : change.PreviousStatus);
  const recorded = unchanged ? row.status : change.CurrentStatus;
  const after = row && recorded ? ReportModel.resultLabel(row) : ReportModel.statusLabel(recorded);
  return /*#__PURE__*/React.createElement("div", {
    className: "change-detail"
  }, /*#__PURE__*/React.createElement("small", null, ReportChanges.describe(basis)), change?.ChangeType === 'AssuranceLost' && /*#__PURE__*/React.createElement("p", null, "The previous assessment verified a pass. The current assessment cannot confirm whether the control still holds."), change?.ChangeType === 'CheckChanged' && /*#__PURE__*/React.createElement("p", null, "This check works differently since the baseline was made. The difference can come from the check and not from the tenant."), change?.ChangeType === 'LeftWindow' && /*#__PURE__*/React.createElement("p", null, "This check searches a log. The events in the baseline are now older than the period it searches. That does not mean they were dealt with."), basis === 'Rename' && /*#__PURE__*/React.createElement("p", null, "Previous setting · ", match.previousSetting), /*#__PURE__*/React.createElement("div", {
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
    drift,
    model
  }), drift && !drift.unsupported && /*#__PURE__*/React.createElement(React.Fragment, null, entry ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h3", null, entry.unchanged ? 'Unchanged' : ReportChanges.name(entry.change)), /*#__PURE__*/React.createElement(ChangeDetail, {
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
  const shown = usePrintPage(page, 25);
  const items = ReportInventoryChanges.index(model);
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
  }, "Baseline comparison"), /*#__PURE__*/React.createElement("h1", null, "Changes")), /*#__PURE__*/React.createElement(SpoEntry, {
    model: model,
    navigate: navigate,
    view: "changes"
  }), /*#__PURE__*/React.createElement(ChangeHeading, {
    drift,
    model
  }), /*#__PURE__*/React.createElement(InventoryChanges, {
    model,
    route,
    update: state => navigate('changes', {
      ...route,
      ...state
    }, true)
  }), drift && !drift.unsupported && Array.isArray(drift.changes) && (all.length === 0 ? /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, drift.incomplete ? 'No changes reported in the available records.' : items ? 'No check has another result since this baseline.' : 'No changes since this baseline.') : /*#__PURE__*/React.createElement("section", {
    className: "card change-list"
  }, items && /*#__PURE__*/React.createElement("h2", null, "Check results"), /*#__PURE__*/React.createElement("div", {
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
  }, "Clear filters")), rows.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map(entry => {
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
    }, ReportChanges.name(change)), /*#__PURE__*/React.createElement("span", null, [ReportModel.statusLabel(change.PreviousStatus), row && change.CurrentStatus ? ReportModel.resultLabel(row) : ReportModel.statusLabel(change.CurrentStatus)].filter(Boolean).join(' → ') || 'Decision')), /*#__PURE__*/React.createElement(ChangeDetail, {
      entry: entry
    }), row && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(row.instanceId, 'history', ids)
    }, "View finding history →"));
  }), /*#__PURE__*/React.createElement(PrintLimit, {
    total: rows.length
  }), pages > 1 && /*#__PURE__*/React.createElement("div", {
    className: "flex change-pager"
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

// The short companion to the full report: the priorities of the Briefing with what was
// found, why it matters and what to do, then the next steps. It names the company, so it is
// private. It never names an account: exposures add only their counted sentence, never the
// list of people behind it, and observed values stay in the full report.
function clientSummary({
  model,
  overrides
}, doc = document.implementation.createHTMLDocument('')) {
  const {
    data,
    totals,
    collection
  } = model;
  const shown = 3;
  const list = items => items.length < 2 ? items.join('') : items.slice(0, -1).join(', ') + ' and ' + items.at(-1);
  const some = names => list(names.length > shown + 1 ? [...names.slice(0, shown), names.length - shown + ' more'] : names);
  const el = (parent, tag, text, className) => {
    const node = doc.createElement(tag);
    if (text != null) node.textContent = String(text);
    if (className) node.className = className;
    parent.append(node);
    return node;
  };
  const visible = key => !overrides?.hiddenElements?.includes(key);
  const {
    priorities,
    more,
    hunt,
    collectorGaps
  } = ReportBriefing.project(model, {
    showIndicators: visible('briefing-indicators'),
    showExposures: visible('briefing-exposures')
  });
  const open = model.open.filter(row => !row.hidden);
  const company = data.tenant?.[0]?.OrgDisplayName;
  const day = ReportDelivery.assessmentDay(model);
  const accent = brandColor('--brand-accent', '#08605d');
  doc.documentElement.lang = 'en';
  doc.title = 'Security assessment: priorities and next steps';
  el(doc.head, 'meta').setAttribute('charset', 'utf-8');
  const viewport = el(doc.head, 'meta');
  viewport.name = 'viewport';
  viewport.content = 'width=device-width,initial-scale=1';
  el(doc.head, 'style', [printMargins(model), 'body{font:1rem/1.5 "Segoe UI",system-ui,sans-serif;margin:auto;max-width:50rem;padding:clamp(1rem,4vw,3rem);color:#243b51;overflow-wrap:anywhere}', 'header{border-top:5px solid ' + brandColor('--brand-accent', '#106b68') + ';padding-top:1rem} header img{display:block;max-width:15rem;max-height:3.5rem;margin-bottom:.8rem}', 'h1,h2,h3,b{color:#142e46} h1{font-size:1.9rem;line-height:1.15;margin:.2rem 0 .4rem} h2{font-size:1.3rem;margin:1.8rem 0 .5rem} h3{font-size:1.08rem;margin:0}', 'p{margin:.3rem 0} small,.note{font-size:.88rem;color:#425b70}', '.facts{display:grid;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,12rem),1fr));margin:1.2rem 0;padding:1rem;background:' + brandColor('--brand-soft', '#edf6f5') + '}', '.facts strong{display:block;font-size:1.65rem;line-height:1.25;color:' + accent + '} .facts small{display:block}', 'ol{margin:0;padding:0;list-style:none} .priorities{counter-reset:n} .priorities>li{counter-increment:n;position:relative;padding:.9rem 0 .9rem 2.6rem;border-top:1px solid #c6d4da}', '.priorities>li::before{content:counter(n);position:absolute;left:0;font-size:1.5rem;line-height:1.2;font-weight:700;color:' + accent + '}', '.level{font-size:.88rem;margin:.1rem 0 .4rem} .level b{text-transform:capitalize} .critical{color:#a12d22} .high{color:#80480a}', 'dl{margin:0;display:grid;grid-template-columns:8.5rem minmax(0,1fr);gap:.3rem .8rem} dt{font-weight:600;color:#142e46} dd{margin:0} dd p{margin:0 0 .25rem}', '.steps{counter-reset:s} .steps li{counter-increment:s;position:relative;padding:.3rem 0 .3rem 2.6rem} .steps li::before{content:counter(s) ".";position:absolute;left:0;font-weight:700;color:' + accent + '}', 'footer{margin-top:1.5rem;border-top:1px solid #c6d4da;padding-top:.6rem}', '@media(max-width:36em){dl{grid-template-columns:1fr;gap:0} dd{margin-bottom:.4rem}}',
  // Two pages: a priority can continue on the next page, but only between its parts.
  '@media print{html{font-size:9.5pt} body{line-height:1.35;padding:0;max-width:none} h1{font-size:1.7rem} h2{margin:.9rem 0 .35rem} h2,h3,.level{break-after:avoid} dt,dd,.steps li{break-inside:avoid}', '.facts{margin:.6rem 0;padding:.45rem 0;border-block:1px solid #98aeb7} .priorities>li{padding-block:.45rem} .level{margin-bottom:.25rem} dl{row-gap:.2rem} .steps li{padding-block:.2rem} footer{margin-top:.7rem;padding-top:.4rem}}'].join(''));
  const main = el(doc.body, 'main');
  const header = el(main, 'header');
  // A white label report carries its logo into the summary.
  const logo = data.whiteLabel && (data.reportLogo || data.tenantLogo);
  if (/^data:image\//.test(logo)) {
    const img = el(header, 'img');
    img.src = logo;
    img.alt = '';
  }
  el(header, 'small', [company, day ? 'Assessed ' + day : 'Assessment date unavailable'].filter(Boolean).join(' · '));
  el(header, 'h1', 'Microsoft 365 security: priorities and next steps');
  el(header, 'p', (totals.total ? 'This assessment ran ' + briefCheckCount(totals.total) + ' on your Microsoft 365 settings.' : hunt.state === 'absent' ? 'This assessment did not check configuration settings.' : 'This assessment looked for signs of compromise. It did not check configuration settings.') + (priorities.length > 1 ? ' Start with the ' + priorities.length + ' priorities below.' : ''));
  if (data.reportExtras?.run?.quickScan) el(header, 'p', 'Quick Scan · Critical and high severity only.');
  if (collection.sections.label) el(header, 'p', collection.sections.label + '.');
  const fact = (parent, label, value, text) => {
    const box = el(parent, 'div', label);
    el(box, 'strong', value);
    el(box, 'small', text);
  };
  const reviews = open.filter(row => row.status === 'Review').length;
  if (totals.total) {
    const facts = el(main, 'div', null, 'facts');
    const {
      observed
    } = totals;
    const levels = ['critical', 'high'].map(level => [open.filter(row => row.status !== 'Review' && row.severity === level).length, level]).filter(([count]) => count).map(([count, level]) => count + ' ' + level);
    fact(facts, 'Observed pass rate', observed.denominator ? observed.percent + '%' : 'Unavailable', observed.denominator ? observed.numerator + ' of ' + observed.denominator + ' scored checks passed' : 'No scored checks');
    fact(facts, 'To fix', open.length - reviews, levels.length ? levels.join(' · ') + ' severity' : 'Failures and warnings');
    fact(facts, 'To confirm', reviews, reviews ? 'A person has to check these' : 'No manual checks are open');
  }

  // Check names are the bridge to the full report, so a reader can find the evidence.
  const names = rows => [...new Set(rows.map(row => row.setting || row.checkId))];
  const single = {
    Fail: 'This check failed.',
    Warning: 'This check raised a warning.',
    Review: 'This check needs a person to confirm it.'
  };
  function found({
    key,
    rows,
    exposures,
    grouped
  }) {
    if (!grouped && rows.length === 1) return [single[rows[0].status]];
    return [...exposures.slice(0, 2).map(item => item.sentence), rows.length > 0 && briefCheckCount(rows.length) + (key === 'compromise' ? ' flagged activity: ' : rows.length === 1 ? ' needs attention: ' : ' need attention: ') + some(names(rows)) + '.'];
  }
  function why(group) {
    return group.impact || group.rows[0]?.impact || group.rows[0]?.rationale;
  }
  // The original fix can be a command. The full report has it, so say what to do in words.
  function fix(group) {
    if (group.grouped) return [...new Set([group.guidance, ...group.exposures.slice(0, 2).map(item => item.fix)])];
    return [group.rows.every(row => row.status === 'Review') ? 'Have an administrator confirm this setting. The full report says what to look for.' : 'Compare the current setting with the recommended one and change it. The full report has both values and the steps.'];
  }
  el(main, 'h2', priorities.length === 1 ? 'Top priority' : 'Top priorities');
  if (!priorities.length) el(main, 'p', !open.length && collection.state === 'Complete' ? 'No open work was found in the selected scope.' : 'No priorities could be ranked. Review what was collected in the full report.');
  const ranked = priorities.length ? el(main, 'ol', null, 'priorities') : null;
  for (const group of priorities) {
    const item = el(ranked, 'li');
    el(item, 'h3', group.headline);
    const line = el(item, 'p', null, 'level');
    el(line, 'b', group.level, group.level);
    const timing = BriefPriorities.timing(group.rows);
    line.append(' severity' + (timing ? ' · Timing: ' + timing : ''));
    const parts = el(item, 'dl');
    for (const [title, texts] of [['What we found', found(group)], ['Why it matters', [why(group)]], ['What to do', fix(group)]]) {
      if (!texts.some(Boolean)) continue;
      el(parts, 'dt', title);
      const body = el(parts, 'dd');
      for (const text of texts.filter(Boolean)) el(body, 'p', text);
    }
  }
  if (more.length) el(main, 'p', 'Also found: ' + list(more.map(group => group.label)) + '.');
  const plan = el(main, 'section');
  el(plan, 'h2', 'Next steps');
  const steps = el(plan, 'ol', null, 'steps');
  const step = (title, text) => {
    const item = el(steps, 'li');
    el(item, 'b', title);
    item.append(' ' + text);
  };
  // Topic names say more to a client than one check's name. Use a check only when no topic fits.
  const topics = rows => {
    const email = rows.filter(row => BriefPriorities.isEmail(row.checkId));
    const groups = BriefPriorities.place(BriefPriorities.rank(rows.filter(row => !email.includes(row))), BriefPriorities.email(email));
    const known = groups.map(group => BriefPriorities.publicTopic(group)?.[0]).filter(Boolean);
    return (known.length ? known : groups.map(group => group.label)).slice(0, shown);
  };
  if (priorities.length) step('Agree on owners and dates.', 'Give each priority above one owner and a target date.');
  if ([...priorities, ...more].some(group => group.key === 'compromise')) step('Look into the flagged activity.', 'Do this with your security team before you change the settings involved.');
  const laneTitles = {
    now: 'Fix what is marked Now.',
    soon: 'Plan what comes Next.',
    later: 'Schedule the work for Later.'
  };
  const unlisted = [];
  for (const [lane, title] of Object.entries(laneTitles)) {
    const rows = open.filter(row => row.effectiveLane === lane);
    if (!ReportBriefing.laneVisible(overrides, lane)) {
      if (rows.length) unlisted.push(rows.length + ' for ' + briefLanes[lane]);
    } else if (rows.length) step(title, briefCheckCount(rows.length) + ', starting with ' + list(topics(rows)) + '.');
  }
  const gaps = collectorGaps || ReportModel.unassessedReasons(totals, ['NotCollected', 'Unknown', 'Skipped']).join(' · ');
  if (gaps) step('Close the gaps in this assessment.', 'Some data is missing: ' + gaps + '. A missing result is not a pass.');else if (collection.state !== 'Complete') step('Check the scope.', 'The run did not confirm which services were assessed.');
  if (hunt.state === 'inconclusive') step('Repeat the compromise checks.', 'Some could not examine everything, so nothing found is not a clean result.');
  if (open.length) step('Assess again after the changes.', 'Repeat the affected checks to confirm that the fixes work.');else if (totals.total) step('Assess again regularly.', 'Settings and accounts change over time.');
  const {
    files,
    privateRun
  } = ReportDelivery.boundary(model);
  const workbook = !privateRun && data.xlsxFileName || files.some(file => file.kind === 'workbook' && file.availability === 'Available');
  el(main, 'h2', 'Where to find the details');
  el(main, 'p', 'The full report has every check with its evidence and how to fix it.' + (workbook ? ' The compliance workbook shows the results for each framework.' : ''));
  const footer = el(main, 'footer');
  const decided = model.findings.filter(row => row.decision?.state === 'Active').length;
  const hidden = model.open.length - open.length;
  for (const text of [decided && briefCheckCount(decided) + (decided === 1 ? ' has' : ' have') + ' an accepted risk or attestation and ' + (decided === 1 ? 'is' : 'are') + ' not counted as open.', hidden && briefCheckCount(hidden) + ' left out by the assessor. This does not change the pass rate.', model.elsewhere.length > 0 && briefCheckCount(model.elsewhere.length) + ' for frameworks that were not chosen for this assessment ' + (model.elsewhere.length === 1 ? 'is' : 'are') + ' left out here and listed in the full report. This does not change the pass rate.', unlisted.length > 0 && 'Open checks not listed in the next steps: ' + list(unlisted) + '.', 'These results reflect the selected scope at the time of assessment. They do not certify compliance.']) if (text) el(footer, 'p', text, 'note');
  return '<!doctype html>\n' + doc.documentElement.outerHTML;
}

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

  // Name a family by what its key is in the standard: "Section 5", not a bare "5".
  function familyCode(def, key) {
    if (!key) return '';
    if (def.groupBy === 'hipaa-section') return '§164.' + key;
    const kind = typeof def.groupLabel === 'string' && def.groupLabel || 'section';
    return /^\d/.test(key) ? kind[0].toUpperCase() + kind.slice(1) + ' ' + key : key;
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
      Status: row.outcome === 'NotCollected' ? ReportModel.resultLabel(row) : row.status,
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
  // The live report opens its embedded copy. A moved file links to the one beside it.
  function workbook(data, open) {
    if (open) return {
      open
    };
    const file = data.xlsxFileName;
    const {
      privateRun,
      blocked
    } = ReportDelivery.boundary({
      data
    });
    return !privateRun && !blocked && typeof file === 'string' && /^[^<>:"/\\|?*\x00-\x1f]+\.xlsx$/i.test(file) ? {
      file
    } : null;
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
    familyCode,
    csv,
    download,
    workbook,
    explore,
    controlPreview
  };
})();
function ComplianceWorkbookButton({
  workbook
}) {
  if (!workbook) return null;
  return workbook.open ? /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: workbook.open
  }, "Original workbook") : /*#__PURE__*/React.createElement("a", {
    className: "btn",
    download: workbook.file,
    href: './' + encodeURIComponent(workbook.file)
  }, "Original workbook");
}
function ComplianceWorkbook({
  data,
  row,
  onWorkbook
}) {
  const workbook = ReportCompliance.workbook(data, onWorkbook);
  const objectives = row?.scf?.assessmentObjectives;
  const base = row?.checkId?.replace(/\.\d+$/, '');
  return /*#__PURE__*/React.createElement("div", {
    className: "cmp-workbook"
  }, /*#__PURE__*/React.createElement(ComplianceWorkbookButton, {
    workbook: workbook
  }), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, workbook ? /*#__PURE__*/React.createElement(React.Fragment, null, "See the ", /*#__PURE__*/React.createElement("strong", null, "Verification"), " worksheet for SCF objectives when available", base && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", base), ".") : 'No companion workbook was linked to this report.'), Array.isArray(objectives) && objectives.length > 0 && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "SCF objectives (", objectives.length, ")"), objectives.map((obj, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, /*#__PURE__*/React.createElement("strong", null, obj.aoId), " ", obj.text))));
}
function ComplianceAbout({
  def,
  workbook
}) {
  return /*#__PURE__*/React.createElement("details", {
    className: "cmp-about"
  }, /*#__PURE__*/React.createElement("summary", null, "About this framework and its pass rate"), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, def.full || def.id), " · ", def.id), def.desc && /*#__PURE__*/React.createElement("p", null, def.desc), def.unlisted && /*#__PURE__*/React.createElement("p", null, "The report includes this mapping without a framework definition."), /*#__PURE__*/React.createElement("p", null, "The pass rate counts each pass, failure or warning once. Checks to review are left out of it. A check can appear on several rows when it maps to more than one control."), /*#__PURE__*/React.createElement("p", null, workbook ? /*#__PURE__*/React.createElement(React.Fragment, null, "The original workbook’s ", /*#__PURE__*/React.createElement("strong", null, "Verification"), " worksheet lists SCF objectives when available.") : 'No companion workbook was linked to this report.'), /^https?:\/\/\S+$/i.test(def.url) && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("a", {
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
  }, Object.entries(stats.outcomes).map(([status, count]) => count > 0 && /*#__PURE__*/React.createElement("span", {
    key: status,
    "data-tone": status,
    title: count + ' ' + ReportModel.statusLabel(status),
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
  }, /*#__PURE__*/React.createElement("strong", null, denominator ? percent + '%' : '—'), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, denominator ? numerator + ' of ' + denominator + ' passed' : 'No scored checks'));
}
function ComplianceHead({
  name,
  pick
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: 'cmp-grid cmp-head' + (pick ? ' cmp-pickable' : ''),
    "aria-hidden": "true"
  }, pick && /*#__PURE__*/React.createElement("span", null), /*#__PURE__*/React.createElement("span", null, name), /*#__PURE__*/React.createElement("span", null, "Checks"), /*#__PURE__*/React.createElement("span", null, "Failed"), /*#__PURE__*/React.createElement("span", null, "To review"), /*#__PURE__*/React.createElement("span", null, "Pass rate"));
}

// Families, controls and frameworks share one row, so the two tabs read the same way.
function ComplianceRow({
  name,
  heading,
  note,
  stats,
  open,
  browse,
  pick
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: 'cmp-grid' + (pick ? ' cmp-pickable' : ''),
    "data-picked": pick?.checked || undefined
  }, pick && /*#__PURE__*/React.createElement("label", {
    className: "cmp-tick"
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: pick.checked,
    onChange: pick.toggle,
    "aria-label": 'Select ' + heading
  })), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link cmp-name",
    onClick: open
  }, /*#__PURE__*/React.createElement("span", null, name), note && /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, note)), [['', stats.total, 'checks'], ['Fail', stats.counts.Fail, 'failed'], ['Review', stats.counts.Review, 'to review']].map(([status, count, unit]) => /*#__PURE__*/React.createElement("button", {
    key: unit,
    className: "cmp-link cmp-count",
    disabled: !count,
    "aria-label": heading + ' · ' + count + ' ' + unit,
    onClick: () => browse(status)
  }, count, /*#__PURE__*/React.createElement("span", {
    className: "cmp-narrow"
  }, " ", unit))), /*#__PURE__*/React.createElement("div", {
    className: "cmp-chart"
  }, /*#__PURE__*/React.createElement(ComplianceDistribution, {
    stats: stats
  }), /*#__PURE__*/React.createElement(ComplianceRate, {
    stats: stats
  })));
}
function ComplianceSummary({
  scope,
  navigate,
  children,
  actions
}) {
  const {
    def,
    rows,
    stats
  } = scope;
  const label = def.full || def.id;
  const browse = status => ReportCompliance.explore(navigate, status ? rows.filter(row => row.outcome === status) : rows, label + (status ? ' · ' + ReportModel.statusLabel(status) : ''), def.id);
  return /*#__PURE__*/React.createElement("div", {
    className: "card cmp-overview"
  }, actions, /*#__PURE__*/React.createElement("div", {
    className: "cmp-summary"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, "Pass rate"), /*#__PURE__*/React.createElement(ComplianceRate, {
    stats: stats
  })), /*#__PURE__*/React.createElement("div", {
    className: "cmp-breakdown"
  }, /*#__PURE__*/React.createElement(ComplianceDistribution, {
    stats: stats
  }), /*#__PURE__*/React.createElement("div", {
    className: "cmp-legend"
  }, Object.entries(stats.outcomes).map(([status, count]) => count > 0 && /*#__PURE__*/React.createElement("button", {
    key: status,
    className: "cmp-link",
    onClick: () => browse(status)
  }, /*#__PURE__*/React.createElement("span", {
    className: "cmp-dot",
    "data-tone": status
  }), count, " ", ReportModel.statusLabel(status))), /*#__PURE__*/React.createElement("button", {
    className: "cmp-link cmp-all",
    disabled: !rows.length,
    onClick: () => browse()
  }, "View all ", rows.length, " ", rows.length === 1 ? 'check' : 'checks')))), children);
}
function ComplianceProfiles({
  totals,
  selected,
  update
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "cmp-profiles",
    role: "group",
    "aria-label": "Profiles"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h3", null, "Profiles"), /*#__PURE__*/React.createElement("small", {
    className: "muted"
  }, selected.length ? 'Checks in any selected profile' : 'All profiles')), /*#__PURE__*/React.createElement("div", {
    className: "cmp-tiles"
  }, [...totals].map(([key, count]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    className: "cmp-tile",
    disabled: !count,
    "aria-pressed": selected.includes(key),
    onClick: () => update({
      selected: selected.includes(key) ? selected.filter(k => k !== key) : [...selected, key]
    })
  }, /*#__PURE__*/React.createElement("span", null, key), ' ', /*#__PURE__*/React.createElement("strong", null, count)))));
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
  const shown = usePrintPage(index, perPage);
  const {
    def,
    mode
  } = scope;
  if (!scope.buckets.length) return /*#__PURE__*/React.createElement("p", {
    className: "card",
    role: "status"
  }, scope.query || scope.selected.length ? 'No mappings match the current filters.' : 'No checks map to this framework in the report.');
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card cmp-list"
  }, /*#__PURE__*/React.createElement(ComplianceHead, {
    name: mode === 'controls' ? 'Control' : 'Family'
  }), scope.buckets.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map(({
    key,
    label,
    rows,
    stats
  }) => {
    // A bare section number under a name reads like a count, so say what it is.
    const code = mode === 'controls' ? '' : ReportCompliance.familyCode(def, key);
    const name = code && key === label ? code : label;
    const note = code && key !== label ? code : '';
    const heading = note ? label + ' · ' + note : name;
    const browse = status => ReportCompliance.explore(navigate, status ? rows.filter(row => row.outcome === status) : rows, [def.full || def.id, heading, status && ReportModel.statusLabel(status)].filter(Boolean).join(' · '), def.id, mode === 'controls' ? key : undefined);
    return /*#__PURE__*/React.createElement(ComplianceRow, {
      key: key,
      name,
      heading,
      note,
      stats,
      browse,
      open: () => browse()
    });
  })), /*#__PURE__*/React.createElement(PrintLimit, {
    total: scope.buckets.length
  }), total > 1 && /*#__PURE__*/React.createElement("div", {
    className: "cmp-row cmp-pager"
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
function ComplianceSegments({
  label,
  items,
  value,
  choose
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "cmp-segments",
    role: "group",
    "aria-label": label
  }, items.map(([key, name, count]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": value === key,
    disabled: count === 0,
    onClick: () => choose(key)
  }, name, count != null && /*#__PURE__*/React.createElement("strong", null, " ", count))));
}

// Every framework is listed, so there is no comparison to set up first. Ticking
// rows only narrows the table to the ones the reader wants side by side.
function ComplianceComparison({
  index,
  picked,
  only,
  sort,
  focus,
  update,
  navigate
}) {
  const rates = entry => entry.stats.observed.percent ?? -1;
  const all = [...index.defs].map(([id, def]) => ({
    id,
    label: def.full || id,
    stats: index.summary(id)
  }));
  const narrowed = only && picked.length > 0;
  const entries = narrowed ? all.filter(entry => picked.includes(entry.id)) : all;
  entries.sort((a, b) => (sort === 'name' ? 0 : sort === 'gaps' ? b.stats.counts.Fail - a.stats.counts.Fail : sort === 'count' ? b.stats.total - a.stats.total : sort === 'lowest' ? !a.stats.observed.denominator - !b.stats.observed.denominator || rates(a) - rates(b) : rates(b) - rates(a)) || a.label.localeCompare(b.label));
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Every framework in this report, across all profiles. Tick the ones to see side by side, then choose Selected. Each covers different checks, so pass rates do not measure equal risk."), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row cmp-toolbar"
  }, /*#__PURE__*/React.createElement(ComplianceSegments, {
    label: "Frameworks shown",
    value: narrowed ? 'selected' : 'all',
    items: [['all', 'All frameworks', all.length], ['selected', 'Selected', picked.length]],
    choose: key => update({
      only: key === 'selected'
    })
  }), picked.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "cmp-link",
    onClick: () => update({
      picked: [],
      only: false
    })
  }, "Clear selection"), /*#__PURE__*/React.createElement("label", {
    className: "cmp-sort"
  }, "Sort by ", /*#__PURE__*/React.createElement("select", {
    value: sort,
    onChange: e => update({
      sort: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: "rate"
  }, "Highest pass rate"), /*#__PURE__*/React.createElement("option", {
    value: "lowest"
  }, "Lowest pass rate"), /*#__PURE__*/React.createElement("option", {
    value: "gaps"
  }, "Most failed checks"), /*#__PURE__*/React.createElement("option", {
    value: "count"
  }, "Most checks"), /*#__PURE__*/React.createElement("option", {
    value: "name"
  }, "Name")))), /*#__PURE__*/React.createElement("div", {
    className: "card cmp-list"
  }, /*#__PURE__*/React.createElement(ComplianceHead, {
    name: "Framework",
    pick: true
  }), entries.map(({
    id,
    label,
    stats
  }) => {
    const checked = picked.includes(id);
    const next = checked ? picked.filter(key => key !== id) : [...picked, id];
    return /*#__PURE__*/React.createElement(ComplianceRow, {
      key: id,
      stats,
      name: label,
      heading: label,
      open: () => focus(id),
      pick: {
        checked,
        toggle: () => update({
          picked: next,
          only: only && next.length > 0
        })
      },
      browse: status => ReportCompliance.explore(navigate, index.mappings(id).entries.map(entry => entry.row).filter(row => !status || row.outcome === status), label + (status ? ' · ' + ReportModel.statusLabel(status) : ''), id)
    });
  })));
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
  onWorkbook,
  preferences,
  setPreferences
}) {
  const index = ReportCompliance.catalog(model);
  const {
    defs,
    initial
  } = index;
  const scope = route.scope || {};
  const id = defs.has(scope.id) ? scope.id : initial;
  const def = defs.get(id);
  const compare = scope.mode === 'compare';
  const hasBaselines = React.useMemo(() => ReportBaselines.groups(model).length > 0, [model]);
  const baselines = hasBaselines && scope.mode === 'baselines';
  const mode = scope.mode === 'controls' || scope.mode === 'handoff' && id === 'cmmc' ? scope.mode : 'families';
  const handoff = mode === 'handoff';
  const selected = scope.selected || [];
  const query = scope.query || '';
  const picked = [].concat(scope.picked || []).filter(key => defs.has(key));
  const update = patch => navigate('compliance', {
    scope: {
      ...scope,
      page: 0,
      ...patch
    }
  }, true);
  // Filters belong to one framework. The view, and any comparison, carry over.
  const pick = value => update({
    id: value,
    selected: [],
    query: '',
    mode: value !== 'cmmc' && handoff ? 'families' : mode
  });
  const focus = value => update({
    id: value,
    selected: [],
    query: '',
    mode: 'families'
  });
  const project = !compare && !baselines && id;
  // The overview describes the framework and its profiles. The search narrows only the table and its export.
  const overall = React.useMemo(() => project ? ReportCompliance.project(model, {
    id,
    selected
  }) : null, [model, project, id, scope.selected]);
  const view = React.useMemo(() => project && !handoff ? ReportCompliance.project(model, {
    id,
    selected,
    mode,
    query
  }) : null, [model, project, id, scope.selected, mode, query, handoff]);
  const workbook = ReportCompliance.workbook(model.data, onWorkbook);
  const unit = mode === 'controls' ? ['control', 'controls'] : ['family', 'families'];
  return /*#__PURE__*/React.createElement("section", {
    className: "cmp",
    "aria-label": "Compliance"
  }, /*#__PURE__*/React.createElement("header", null, /*#__PURE__*/React.createElement("h1", null, "Compliance"), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Review evidence mapped to each standard. Mappings support audit preparation and do not establish compliance.")), !defs.size ? /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "This report contains no framework definitions or mappings.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "Compliance view"
  }, /*#__PURE__*/React.createElement("button", {
    "aria-pressed": !compare && !baselines,
    onClick: () => (compare || baselines) && update({
      mode: 'families'
    })
  }, "By framework"), /*#__PURE__*/React.createElement("button", {
    "aria-pressed": compare,
    onClick: () => update({
      mode: 'compare'
    })
  }, "Compare frameworks"), hasBaselines && /*#__PURE__*/React.createElement("button", {
    "aria-pressed": baselines,
    onClick: () => update({
      mode: 'baselines'
    })
  }, "Device baselines")), baselines ? /*#__PURE__*/React.createElement(ComplianceBaselines, {
    model,
    scope,
    update,
    navigate,
    preferences,
    setPreferences
  }) : compare ? /*#__PURE__*/React.createElement(ComplianceComparison, {
    index,
    picked,
    focus,
    update,
    navigate,
    only: !!scope.only,
    sort: scope.sort || 'rate'
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(ComplianceSummary, {
    scope: overall,
    navigate: navigate,
    actions: /*#__PURE__*/React.createElement("div", {
      className: "cmp-top"
    }, /*#__PURE__*/React.createElement("label", {
      className: "cmp-pick"
    }, "Framework", /*#__PURE__*/React.createElement("select", {
      onChange: e => pick(e.target.value),
      value: id
    }, [...defs].map(([key, item]) => /*#__PURE__*/React.createElement("option", {
      key: key,
      value: key
    }, item.full || key)))), /*#__PURE__*/React.createElement(ComplianceWorkbookButton, {
      workbook: workbook
    }))
  }, overall.totals.size > 0 && /*#__PURE__*/React.createElement(ComplianceProfiles, {
    totals: overall.totals,
    selected,
    update
  }), /*#__PURE__*/React.createElement(ComplianceAbout, {
    def: def,
    workbook: workbook
  })), /*#__PURE__*/React.createElement("div", {
    className: "cmp-row cmp-toolbar"
  }, /*#__PURE__*/React.createElement(ComplianceSegments, {
    label: "Group results by",
    value: mode,
    choose: key => update({
      mode: key,
      query: ''
    }),
    items: [['families', 'Families'], ['controls', 'Controls'], ...(id === 'cmmc' ? [['handoff', 'CMMC handoff']] : [])]
  }), view && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: query,
    placeholder: mode === 'controls' ? 'Find a control' : 'Find a family',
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
  }, "Clear filters"), /*#__PURE__*/React.createElement("span", {
    className: "muted cmp-tally",
    "aria-live": "polite"
  }, view.buckets.length, " ", unit[+(view.buckets.length !== 1)]), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !view.rows.length,
    onClick: () => ReportCompliance.download(ReportCompliance.mappingRows(view), 'Assessment-Mappings.csv')
  }, "Export mappings"))), handoff ? /*#__PURE__*/React.createElement(ComplianceHandoff, {
    model,
    navigate
  }) : /*#__PURE__*/React.createElement(ComplianceTable, {
    scope: view,
    navigate,
    page: scope.page,
    update
  }))));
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
          id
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
const caSymbols = {
  Broad: 'checkCircle',
  Covered: 'checkCircle',
  'In scope': 'checkCircle',
  Excluded: 'ban',
  Exceptions: 'warning',
  Limited: 'settings',
  Optional: 'choice',
  Partial: 'partial',
  'No equivalent': 'warning',
  'Report-only': 'preview',
  'Needs verification': 'verify',
  Unknown: 'verify',
  'Not targeted': 'minus',
  'No match': 'minus',
  'Account disabled': 'ban',
  'Loses coverage': 'warning',
  'Gains coverage': 'shield',
  'Still covered': 'checkCircle',
  'Already covered': 'checkCircle',
  'No change': 'minus'
};
const caLabels = {
  coverage: {
    Broad: 'Required',
    Exceptions: 'Has exclusions',
    Limited: 'Conditional',
    Optional: 'One option',
    'Needs verification': 'Verify scope'
  },
  assignment: {
    'In scope': 'User in scope',
    Excluded: 'User excluded',
    'Needs verification': 'Verify user assignment',
    'Not targeted': 'User not targeted'
  },
  projected: {
    'In scope': 'Would include user',
    Excluded: 'Would exclude user',
    'Needs verification': 'Verify user assignment',
    'Not targeted': 'User not targeted'
  },
  state: {
    Enabled: 'Policy enabled',
    Disabled: 'Policy disabled',
    'Report-only': 'Report-only policy'
  }
};
function caText(value, kind) {
  return Object.hasOwn(caLabels[kind] || {}, value) ? caLabels[kind][value] : value;
}
function CaTag({
  children,
  kind
}) {
  return /*#__PURE__*/React.createElement("strong", {
    className: "ca-tag",
    "data-ca": children,
    "data-kind": kind
  }, kind === 'state' ? /*#__PURE__*/React.createElement("i", {
    "aria-hidden": "true"
  }) : Object.hasOwn(caSymbols, children) && /*#__PURE__*/React.createElement(ShellIcon, {
    name: caSymbols[children],
    size: 16
  }), caText(children, kind));
}
function CaPolicy({
  p,
  inventory,
  navigate,
  note,
  status,
  assignment = false,
  showAudience,
  inventoryRow = false
}) {
  const {
    excluded
  } = p;
  const {
    src,
    label
  } = inventory;
  const sections = CaAnalysis.describe(p, label);
  const session = CaAnalysis.sessionText(p.session).join(', ');
  const showStatus = status && status !== CaAnalysis.states[p.state];
  const state = /*#__PURE__*/React.createElement(CaTag, {
    kind: "state"
  }, CaAnalysis.states[p.state]);
  return /*#__PURE__*/React.createElement("details", {
    className: "ca-policy"
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", {
    className: "ca-policy-title"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 17
  }), /*#__PURE__*/React.createElement("b", null, p.name), !inventoryRow && state), /*#__PURE__*/React.createElement("span", {
    className: "ca-controls"
  }, p.grant && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("em", null, p.block ? 'Action' : 'Requires'), " ", p.grant), session && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("em", null, "Session"), " ", session), !p.grant && !p.session && 'No controls recorded'), (showStatus || note) && /*#__PURE__*/React.createElement("span", {
    className: 'ca-reason' + (showStatus ? ' ca-decision' : '')
  }, showStatus && /*#__PURE__*/React.createElement(CaTag, {
    kind: !assignment ? 'coverage' : p.enabled ? 'assignment' : 'projected'
  }, status), note && /*#__PURE__*/React.createElement("span", null, note)), inventoryRow && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", {
    className: "ca-exclusion-count",
    "data-any": !!excluded.length
  }, ReportAssessment.count(excluded.length, 'exclusion')), state)), /*#__PURE__*/React.createElement("div", {
    className: "ca-policy-details"
  }, sections.map(({
    title,
    pairs
  }) => /*#__PURE__*/React.createElement("section", {
    key: title,
    "aria-label": title
  }, /*#__PURE__*/React.createElement("h4", null, title), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: pairs
  })))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, showAudience && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => showAudience(p.id)
  }, "View users for this policy →"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: src.sourceId,
      ordinal: p.index + 1
    })
  }, "Source record ", p.index + 1, " →")));
}
function CaSelect({
  title,
  value,
  options,
  change
}) {
  return /*#__PURE__*/React.createElement("label", null, title, /*#__PURE__*/React.createElement("select", {
    value: value || '',
    onChange: e => change(e.target.value)
  }, options.map(([id, label]) => /*#__PURE__*/React.createElement("option", {
    key: id,
    value: id
  }, label))));
}
function CaCoverage({
  directory = {},
  accounts,
  inventory,
  preview,
  previewSwitch,
  navigate,
  initial,
  matches,
  showAudience,
  showUser,
  active,
  accountScope = caDefaultScope,
  setAccountScope
}) {
  const {
    protections,
    cell
  } = CaAnalysis;
  const [filters, set] = useState(initial?.filters || {});
  const [selected, select] = useState(initial?.selected || []);
  const explanation = useRef(null);
  const requested = useRef(false);
  function inspect(c) {
    requested.current = true;
    select([c.key, c.client]);
  }
  useLayoutEffect(() => {
    if (!requested.current) return;
    requested.current = false;
    explanation.current?.focus({
      preventScroll: true
    });
    explanation.current?.scrollIntoView({
      block: 'start'
    });
  }, [selected]);
  const {
    policies,
    label
  } = inventory;
  const assignments = new Map(),
    apps = new Set(),
    platforms = new Set(),
    locations = new Set();
  for (const p of policies) {
    for (const {
      kind,
      id
    } of [...p.included, ...p.excluded]) {
      if (['Users', 'Groups', 'Roles'].includes(kind) && !CaAnalysis.all([id]) && id !== 'GuestsOrExternalUsers') assignments.set(kind + '|' + id, kind.slice(0, -1) + ' · ' + label(id));
    }
    // All and Office 365 can target SharePoint without its ID appearing anywhere in the snapshot.
    if (p.appPolicy) apps.add(CaAnalysis.sharePointId);
    for (const id of [...p.d.includeApps, ...p.d.excludeApps]) {
      if (!CaAnalysis.all([id]) && !CaAnalysis.has([CaAnalysis.sharePointId], id)) apps.add(id);
    }
    for (const id of [...p.d.platforms, ...p.d.excludePlatforms]) if (!CaAnalysis.all([id])) platforms.add(id);
    for (const id of [...p.d.locations, ...p.d.excludeLocations]) if (!CaAnalysis.all([id])) locations.add(id);
  }
  const options = list => [...list].map(x => [x, label(x)]).sort((a, b) => a[1].localeCompare(b[1]));
  const levels = [['', 'Any risk'], ['high', 'High'], ['medium', 'Medium'], ['low', 'Low'], ['none', 'None']];
  const matrix = useMemo(() => Object.keys(protections).filter(key => !Object.hasOwn(CaAnalysis.extraControls, key) || policies.some(p => p.offers(key))).map((key, i) => ['browser', 'mobileAppsAndDesktopClients'].map((c, j) => ({
    ...cell(policies, key, c, {
      ...filters,
      matches,
      label
    }, preview),
    slot: i * 2 + j
  }))), [policies, filters, matches, label, preview]);
  const context = !matches && /*#__PURE__*/React.createElement(React.Fragment, null, active.filter(p => p.appPolicy).length, " of ", active.length, " ", preview ? 'selected' : 'enabled', " policies target user sign-ins to apps.");
  const audience = accountScope.admin !== 'Both' ? 'All selected accounts' : !directory.dir?.users.length || accountScope.type === 'Both' ? 'All users' : accountScope.type === 'Guest' ? 'All guests' : 'All members';
  return /*#__PURE__*/React.createElement(React.Fragment, null, context && (directory.dir?.users.length ? /*#__PURE__*/React.createElement(CaAccountFilters, {
    accountScope,
    setAccountScope,
    previewSwitch,
    count: accounts.rows.length,
    total: directory.dir.users.length
  }, context) : /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("p", {
    className: "ca-context"
  }, context), previewSwitch)), /*#__PURE__*/React.createElement("div", {
    className: 'ca-filters ca-scope' + (matches ? ' ca-person-scope' : '')
  }, !matches && /*#__PURE__*/React.createElement(CaSelect, {
    title: "Identity assignment",
    options: [['', audience], ...assignments],
    value: filters.subject && filters.kind + '|' + filters.subject,
    change: v => {
      const [kind, subject] = v.split('|');
      set({
        ...filters,
        kind,
        subject
      });
    }
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Resource",
    options: [['', 'All cloud apps'], ...options(apps)],
    value: filters.app,
    change: app => set({
      ...filters,
      app
    })
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Platform",
    options: [['', 'All platforms'], ...options(platforms)],
    value: filters.platform,
    change: platform => set({
      ...filters,
      platform
    })
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Sign-in risk",
    options: levels,
    value: filters.risk,
    change: risk => set({
      ...filters,
      risk
    })
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "User risk",
    options: levels,
    value: filters.userRisk,
    change: userRisk => set({
      ...filters,
      userRisk
    })
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Location",
    options: [['', 'All locations'], ...options(locations)],
    value: filters.location,
    change: location => set({
      ...filters,
      location
    })
  }), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => set({})
  }, "Reset scope")), /*#__PURE__*/React.createElement(CaCoverageResults, {
    key: JSON.stringify([filters, preview]),
    directory,
    inventory,
    filters,
    matches,
    preview,
    matrix,
    selected,
    inspect,
    explanation,
    navigate,
    showAudience,
    showUser,
    accountScope
  }));
}
function CaCoverageResults({
  directory,
  inventory,
  filters,
  matches,
  preview,
  matrix,
  selected,
  inspect,
  explanation,
  navigate,
  showAudience,
  showUser,
  accountScope
}) {
  const {
    clients,
    protections
  } = CaAnalysis;
  const {
    label
  } = inventory;
  const coverage = useCaCoverageScan({
    directory,
    inventory,
    filters,
    matches,
    preview,
    matrix,
    accountScope
  });
  const {
    hasDirectory,
    rows,
    totals,
    disabled
  } = coverage;
  if (disabled && !rows.length) return /*#__PURE__*/React.createElement("section", {
    className: "card ca-results",
    role: "status"
  }, /*#__PURE__*/React.createElement("h2", null, disabled === 1 ? 'The only matching account is disabled' : 'All matching accounts are disabled'), /*#__PURE__*/React.createElement("p", null, "Turn on ", /*#__PURE__*/React.createElement("b", null, "Include disabled accounts"), " to see modern and legacy coverage for ", ReportAssessment.count(disabled, 'account'), " in this scope."));
  if (coverage.otherAdmin && !rows.length) return /*#__PURE__*/React.createElement("section", {
    className: "card ca-results",
    role: "status"
  }, /*#__PURE__*/React.createElement("h2", null, "No confirmed ", accountScope.admin === 'Admin' ? 'admins' : 'non-admins', " match this selection"), /*#__PURE__*/React.createElement("p", null, "Choose ", /*#__PURE__*/React.createElement("b", null, "Both"), " under Admin status to review all matching accounts. ", coverage.accountNote), !!coverage.unverified && /*#__PURE__*/React.createElement("p", null, "Run a new Identity assessment with access to role assignments and group memberships to verify admin status."));
  if (coverage.otherType && !rows.length) return /*#__PURE__*/React.createElement("section", {
    className: "card ca-results",
    role: "status"
  }, /*#__PURE__*/React.createElement("h2", null, "No ", accountScope.type === 'Guest' ? 'guests' : 'members', " match this assignment"), /*#__PURE__*/React.createElement("p", null, "Choose ", /*#__PURE__*/React.createElement("b", null, "Both"), " under Account type or change the identity assignment. ", coverage.accountNote));
  const current = matrix.flat().find(x => x.key === selected[0] && x.client === selected[1]);
  const blocks = matrix.at(-1).find(c => c.client === selected[1]);
  const outcome = c => c.status === 'No match' && !inventory.complete ? 'Unknown' : c.status;
  const explanations = {
    Broad: 'At least one policy requires this control across the selected scope.',
    Exceptions: 'A policy targets the selected scope with explicit exceptions. Check who or what remains outside it.',
    Limited: 'Matches depend on narrower assignments or conditions. Compare the restrictions below.',
    Optional: 'This control is one possible way to satisfy a grant. Another choice may satisfy it.',
    'Report-only': 'Only report-only policies match. They do not enforce this control.',
    Excluded: 'Matching policies explicitly exclude this selection.',
    'Needs verification': 'The user’s assignment cannot be confirmed from this snapshot.',
    'No match': 'No matching policy was found for this control. Other controls may still apply.',
    Unknown: 'Policy details are incomplete for this assessment.'
  };
  const summary = c => CaModern.summary(c, totals[c.slot], rows.length, preview);
  const policies = current?.results.map(({
    p,
    status,
    reasons,
    exceptions,
    out,
    identity
  }) => /*#__PURE__*/React.createElement(CaPolicy, {
    inventory,
    navigate,
    p,
    showAudience,
    status,
    key: p.id,
    note: out || [identity?.note, ...reasons, exceptions.length ? 'Excludes ' + exceptions.map(x => label(x.id)).join(', ') : ''].filter(Boolean).join(' · ')
  }));
  return /*#__PURE__*/React.createElement("div", {
    className: "ca-overview"
  }, /*#__PURE__*/React.createElement("section", {
    className: "ca-matrix card"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-matrix-title"
  }, /*#__PURE__*/React.createElement("h2", null, hasDirectory ? 'Modern client coverage' : 'What do modern sign-ins require?'), /*#__PURE__*/React.createElement("p", null, hasDirectory ? 'Select a count to see who’s missing a requirement and why.' : 'Choose a control to see the policies behind it.')), /*#__PURE__*/React.createElement(TableWrap, null, /*#__PURE__*/React.createElement("table", {
    "aria-label": "Modern client requirements"
  }, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Control"), matrix[0].map(({
    client
  }, i) => /*#__PURE__*/React.createElement("th", {
    key: client,
    scope: "col",
    "data-current": current?.client === client
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: ['browser', 'devices'][i],
    size: 17
  }), clients[client]))))), /*#__PURE__*/React.createElement("tbody", null, matrix.map(row => /*#__PURE__*/React.createElement("tr", {
    key: row[0].key,
    "data-current": current?.key === row[0].key
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, protections[row[0].key]), row.map(c => {
    const status = outcome(c),
      title = caText(status, 'coverage');
    const count = totals && summary(c);
    const text = count ? [count.headline, count.hint].filter(Boolean).join(' ') : hasDirectory ? 'Checking accounts' : title;
    const name = [protections[c.key], clients[c.client], text].join(' · ');
    return /*#__PURE__*/React.createElement("td", {
      key: c.client,
      "data-client": clients[c.client]
    }, /*#__PURE__*/React.createElement("button", {
      type: "button",
      "data-ca": status,
      "data-tone": count?.tone,
      "aria-pressed": c === current,
      "aria-label": name,
      title: hasDirectory ? name : name + ' — ' + explanations[status],
      onClick: () => inspect(c)
    }, count ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", null, count.tone === 'full' && /*#__PURE__*/React.createElement(ShellIcon, {
      name: "checkCircle",
      size: 16
    }), count.headline), count.hint && /*#__PURE__*/React.createElement("small", null, " ", count.hint)) : hasDirectory ? '…' : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(ShellIcon, {
      name: caSymbols[status],
      size: 17
    }), status !== 'No match' && /*#__PURE__*/React.createElement("span", null, title))));
  })))))), hasDirectory ? /*#__PURE__*/React.createElement("small", null, directory.src.status !== 'Complete' && 'Partial directory. ', coverage.accountNote, "Coverage requires a mandatory control across the selected scope.") : /*#__PURE__*/React.createElement("small", null, !matches && 'Policy scope only. ', /*#__PURE__*/React.createElement(ShellIcon, {
    name: "minus",
    size: 17
  }), " No matching policy for this control")), /*#__PURE__*/React.createElement(CaLegacyCoverage, {
    directory,
    coverage,
    inventory,
    matches,
    preview,
    navigate,
    showAudience,
    showUser,
    selected: selected[1],
    choose: client => inspect({
      key: 'block',
      client
    }),
    focus: explanation
  }), current && /*#__PURE__*/React.createElement("section", {
    className: "card ca-results ca-modern-detail",
    key: current.slot
  }, /*#__PURE__*/React.createElement("div", {
    "aria-live": "polite",
    ref: explanation,
    tabIndex: "-1"
  }, /*#__PURE__*/React.createElement("h2", null, protections[current.key], " · ", clients[current.client], " ", hasDirectory ? /*#__PURE__*/React.createElement("span", {
    className: "ca-modern-total"
  }, totals ? summary(current).headline : 'Checking accounts') : /*#__PURE__*/React.createElement(CaTag, {
    kind: "coverage"
  }, outcome(current))), /*#__PURE__*/React.createElement("p", null, !hasDirectory ? explanations[outcome(current)] : current.key === 'block' ? 'A block must apply across the selected scope to count. Allowing modern sign-ins can be intentional.' : 'Each account counts once. A second policy can cover an exclusion. Conditional or optional grants alone do not establish coverage.'), current.key !== 'block' && blocks.results.some(r => (r.p.enabled || preview) && !r.out) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => inspect(blocks)
  }, "A block may take precedence. Inspect blocks →")), hasDirectory && totals && /*#__PURE__*/React.createElement(CaModernBreakdown, {
    key: coverage.scopeKey,
    cell: current,
    coverage,
    preview,
    inventory,
    navigate,
    showAudience,
    showUser
  }), hasDirectory ? !!policies.length && /*#__PURE__*/React.createElement("details", {
    className: "ca-help ca-inactive"
  }, /*#__PURE__*/React.createElement("summary", null, "Review matching policies · ", policies.length), policies) : policies));
}
function CaPolicyInventory({
  items,
  inventory,
  navigate,
  showAudience
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "card ca-inventory"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ca-inventory-head",
    "aria-hidden": "true"
  }, /*#__PURE__*/React.createElement("span", null, "Policy"), /*#__PURE__*/React.createElement("span", null, "Controls"), /*#__PURE__*/React.createElement("span", null, "Scope"), /*#__PURE__*/React.createElement("span", null, "Exclusions"), /*#__PURE__*/React.createElement("span", null, "State"), /*#__PURE__*/React.createElement("span", null, "Audience")), items.map(({
    p
  }) => /*#__PURE__*/React.createElement("article", {
    key: p.id
  }, /*#__PURE__*/React.createElement(CaPolicy, {
    inventoryRow: true,
    p,
    navigate,
    inventory,
    note: p.appPolicy ? (CaAnalysis.all(p.a.includeUsers) ? 'All users' : 'Selected identities') + ' · ' + (CaAnalysis.all(p.d.includeApps) ? 'All apps' : 'Selected apps') : 'Outside the user and app matrix'
  }), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-label": 'View users for ' + p.name,
    onClick: () => showAudience(p.id)
  }, "View users →"))));
}
function CaReviewList({
  inventory,
  active,
  preview,
  navigate,
  view,
  showScope,
  showUser,
  showAudience,
  simulateChange,
  focus
}) {
  const {
    policies,
    label
  } = inventory;
  const [query, search] = useState('');
  const [filter, choose] = useState('');
  const [limit, more] = useState(20);
  const [target, setTarget] = useState(focus || '');
  const {
    states,
    clients
  } = CaAnalysis;
  const pairView = view === 'overlap',
    exceptions = view === 'exclusions';
  const items = useMemo(() => {
    if (pairView) return CaAnalysis.pairs(policies, preview);
    if (exceptions) return active.flatMap(p => p.excluded.map((ex, index) => ({
      p,
      ...ex,
      index,
      type: ex.kind
    })));
    return policies.map(p => ({
      p,
      type: states[p.state]
    }));
  }, [view, active, preview, policies]);
  const filtered = items.filter(({
    p,
    q,
    type
  }) => (!target || p.id === target || q?.id === target) && (!filter || filter === type) && (p.search.includes(query.toLowerCase()) || q?.search.includes(query.toLowerCase())));
  const descriptions = {
    overlap: 'A block wins wherever both policies apply. Otherwise all applicable policies must be satisfied. Similar controls may serve different purposes.',
    exclusions: 'An exclusion affects only its own policy. Compare other policies with a similar requirement before deciding whether an exception leaves a gap.',
    policies: 'Expand a policy to review assignments, exclusions, grants and session conditions. Open its source record to inspect the collected values.'
  };
  function exception(item) {
    const {
      kind,
      id,
      p
    } = item;
    const alternatives = CaAnalysis.alternatives(item, active);
    return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h3", null, label(id), " ", /*#__PURE__*/React.createElement(CaTag, null, kind)), label(id) !== id && /*#__PURE__*/React.createElement("small", {
      className: "muted"
    }, id), kind === 'Users' && !CaAnalysis.all([id]) && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => showUser(id)
    }, "Review this user →"), ['Users', 'Groups', 'Roles', 'Guests'].includes(kind) && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => showAudience(p.id, true)
    }, "Review all excluded users →"), /*#__PURE__*/React.createElement(CaPolicy, {
      p,
      navigate,
      inventory,
      note: "Excluded here"
    }), p.enabled && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => simulateChange(p.id, item.index)
    }, "Simulate removing this exclusion →"), alternatives.length ? alternatives.map(({
      key,
      client,
      candidates,
      filters
    }) => /*#__PURE__*/React.createElement("div", {
      className: "ex-between ca-alternative",
      key: key + client
    }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("b", null, CaAnalysis.protections[key], " · ", clients[client]), /*#__PURE__*/React.createElement("p", null, candidates.length ? 'Possible coverage · ' + candidates.map(q => q.name).join(', ') : 'No alternative requirement found in the analyzed policies.')), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => showScope({
        filters,
        selected: [key, client]
      })
    }, "Trace this exception →"))) : /*#__PURE__*/React.createElement("p", null, "Check the full assignment and sign-in conditions in Entra."));
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", null, descriptions[view]), /*#__PURE__*/React.createElement("div", {
    className: "ca-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Search policies", /*#__PURE__*/React.createElement("input", {
    type: "search",
    placeholder: "Policy, name or ID",
    value: query,
    onChange: e => {
      search(e.target.value);
      more(20);
    }
  })), /*#__PURE__*/React.createElement(CaSelect, {
    title: pairView ? 'Interaction' : exceptions ? 'Exclusion type' : 'State',
    value: filter,
    options: [['', 'All'], ...[...new Set(items.map(i => i.type))].map(t => [t, t])],
    change: v => {
      choose(v);
      more(20);
    }
  }), /*#__PURE__*/React.createElement(CaSelect, {
    title: "Focus policy",
    value: target,
    options: [['', 'All policies'], ...policies.map(p => [p.id, p.name + ' · #' + (p.index + 1)])],
    change: v => {
      setTarget(v);
      more(20);
    }
  }), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      search('');
      choose('');
      setTarget('');
      more(20);
    }
  }, "Reset filters")), /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, filtered.length, " of ", items.length, " ", pairView ? 'potential overlaps' : exceptions ? 'exclusion entries' : 'policies'), view === 'policies' ? !!filtered.length && /*#__PURE__*/React.createElement(CaPolicyInventory, {
    items: filtered.slice(0, limit),
    inventory,
    navigate,
    showAudience
  }) : filtered.slice(0, limit).map((item, i) => {
    const {
      p,
      q,
      shared,
      type
    } = item;
    return /*#__PURE__*/React.createElement("article", {
      className: "card ca-results",
      key: JSON.stringify([p.id, q?.id, item.kind, item.id, i])
    }, pairView ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
      className: "flex"
    }, /*#__PURE__*/React.createElement(CaTag, null, type), /*#__PURE__*/React.createElement("span", null, shared.map(k => clients[k]).join(' · '))), /*#__PURE__*/React.createElement("div", {
      className: "ca-compare"
    }, [p, q].map(policy => /*#__PURE__*/React.createElement(CaPolicy, {
      key: policy.id,
      p: policy,
      inventory,
      navigate
    }))), /*#__PURE__*/React.createElement("p", null, type === 'Block takes precedence' ? 'If both apply, ' + (p.block ? p.name : q.name) + ' blocks access even if the other requirements are met.' : type === 'Similar controls' ? 'Compare assignments and exclusions before treating these as duplicates.' : type === 'Different sessions' ? 'Compare reauthentication intervals and persistent browser settings for inconsistent session behavior.' : 'If both apply, meet the requirements of both policies. OR choices apply within each policy.')) : exception(item));
  }), filtered.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => more(limit + 20)
  }, "Show 20 more"), !filtered.length && /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "No matching entries in the available policy details."));
}
function CaSummary({
  inventory,
  directory,
  users
}) {
  const {
    policies,
    complete
  } = inventory;
  // Each user belongs to two independent breakdowns. Never infer a negative
  // role result from a missing inventory or collapse an unknown type into Member.
  const counts = useMemo(() => {
    const totals = {
      Member: 0,
      Guest: 0,
      Admin: 0,
      'Non-admin': 0
    };
    for (const user of users || []) {
      if (user.type !== 'Unknown') totals[user.type]++;
      if (user.admin !== 'Unknown') totals[user.admin]++;
    }
    return totals;
  }, [users]);
  const selected = users?.length ?? 0;
  const unknownType = selected - counts.Member - counts.Guest;
  const unknownAdmin = selected - counts.Admin - counts['Non-admin'];
  function metrics(items) {
    return /*#__PURE__*/React.createElement("dl", null, items.map(([label, value]) => /*#__PURE__*/React.createElement("div", {
      key: label
    }, /*#__PURE__*/React.createElement("dt", null, label), /*#__PURE__*/React.createElement("dd", null, value.toLocaleString()))));
  }
  return /*#__PURE__*/React.createElement("div", {
    className: "ca-stats card"
  }, /*#__PURE__*/React.createElement("section", {
    className: "ca-policy-stats"
  }, /*#__PURE__*/React.createElement("header", null, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "shield"
  }), "Policy status"), /*#__PURE__*/React.createElement("span", null, policies.length.toLocaleString(), " ", !complete && 'readable ', policies.length === 1 ? 'policy' : 'policies')), metrics([['Enabled', policies.filter(p => p.enabled).length], ['Report-only', policies.filter(p => p.preview).length], ['Disabled', policies.filter(p => p.state === 'disabled').length], ['Enabled with exclusions', policies.filter(p => p.enabled && p.excluded.length).length]])), /*#__PURE__*/React.createElement("section", {
    className: "ca-account-stats",
    "aria-live": "polite",
    "aria-atomic": "true"
  }, /*#__PURE__*/React.createElement("header", null, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "groups"
  }), "Accounts matching filters"), users && /*#__PURE__*/React.createElement("span", null, selected.toLocaleString(), " of ", directory.dir.users.length.toLocaleString(), " selected")), users ? /*#__PURE__*/React.createElement(React.Fragment, null, metrics([['Members', counts.Member], ['Guests', counts.Guest], ['Admins', counts.Admin], ['Non-admins', counts['Non-admin']]]), (directory.src.status !== 'Complete' || unknownType > 0 || unknownAdmin > 0) && /*#__PURE__*/React.createElement("p", null, [directory.src.status !== 'Complete' && 'Partial directory', unknownType > 0 && unknownType.toLocaleString() + ' with unknown account type', unknownAdmin > 0 && unknownAdmin.toLocaleString() + ' with unverified admin status'].filter(Boolean).join(' · '))) : /*#__PURE__*/React.createElement("p", null, "Account counts unavailable. ", directory.src?.canAttach && !directory.table.rows ? 'Open By user to load the directory CSV.' : 'Run an Identity assessment to collect user assignments.')));
}
function recordedZeroPolicies(model, src) {
  return !model.data.ca?.length && !src?.rowCount && model.findings.some(r => /^ENTRA-CA-002(?:\.\d+)?$/.test(r.checkId) && r.status === 'Info' && String(r.current) === '0');
}
function ConditionalAccessPage({
  model,
  navigate,
  route
}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const [message, tell] = useState('');
  const [preview, simulate] = useState(false);
  const [accountScope, setAccountScope] = useState(caDefaultScope);
  const [view, tab] = useState(route.caView || 'coverage');
  const [initial, selectScope] = useState(null);
  const inventory = useMemo(() => CaAnalysis.inventory(model), [model, revision]);
  const directory = useCaDirectory(model);
  const accounts = useCaAccountScope(directory.dir?.users.length ? directory.dir.users : undefined, accountScope);
  const {
    policies,
    src,
    table,
    complete
  } = inventory;
  const active = useMemo(() => policies.filter(p => p.enabled || preview && p.preview), [policies, preview]);
  const checks = model.findings.filter(r => /^CA-/.test(r.checkId) && !r.hidden);
  const states = Array.isArray(model.data.ca) ? model.data.ca : [];
  const empty = recordedZeroPolicies(model, src);
  const tabs = {
    coverage: 'Coverage',
    users: 'By user',
    audience: 'By policy',
    simulate: 'Simulate',
    exclusions: 'Exclusions',
    overlap: 'Potential overlaps',
    policies: 'Policies'
  };
  const canPreview = !['policies', 'audience', 'simulate'].includes(view);
  const previewSwitch = canPreview && /*#__PURE__*/React.createElement(CaSwitch, {
    className: "ca-preview",
    checked: preview,
    change: simulate
  }, "Preview report-only as enabled");
  const directoryView = ['users', 'audience', 'simulate'].includes(view);
  const showAudience = (policyId, excluded = false) => {
    selectScope({
      policyId,
      excluded
    });
    tab('audience');
  };
  const simulateChange = (policyId, index) => {
    selectScope({
      policyId,
      index
    });
    tab('simulate');
  };
  const go = key => {
    tab(key);
    selectScope(null);
  };
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      const rows = await ReportAssessment.verify(src, file);
      ReportAssessment.attached(model).set(src.sourceId, rows);
      tell('Verified the original policy inventory.');
      refresh();
    } catch (err) {
      tell(err.message);
    }
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "ca-page"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Policy review"), /*#__PURE__*/React.createElement("h1", null, "Conditional Access")), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, !!checks.length && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportAssessment.explore(navigate, checks, 'Conditional Access')
  }, "Review ", ReportAssessment.count(checks.length, 'finding'), " →"), src?.readable && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: src.sourceId
    })
  }, "View policy source data →"))), table.local && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, "Verified local file · Reloading removes this data.", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      ReportAssessment.attached(model).delete(src.sourceId);
      refresh();
      tell('');
    }
  }, "Detach file")), message && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), empty ? /*#__PURE__*/React.createElement("p", {
    className: "card"
  }, "The Entra assessment recorded zero Conditional Access policies. Check Security Defaults and the related findings.") : !policies.length ? /*#__PURE__*/React.createElement("div", {
    className: "card ca-results"
  }, /*#__PURE__*/React.createElement("h2", null, "Policy details unavailable"), src?.canAttach && !table.rows && src.headers.includes('PolicyDetails') ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", null, "Choose this run’s 05-Conditional-Access.csv to analyze coverage locally. The report checks its hash before use."), /*#__PURE__*/React.createElement("label", null, "Choose policy CSV ", /*#__PURE__*/React.createElement("input", {
    type: "file",
    accept: ".csv",
    onChange: attach
  }))) : /*#__PURE__*/React.createElement("p", null, "Run the Entra assessment with this version to collect policy assignments and controls. Names and states alone cannot establish coverage."), table.error && /*#__PURE__*/React.createElement("p", null, table.error), !!states.length && /*#__PURE__*/React.createElement("details", {
    open: true
  }, /*#__PURE__*/React.createElement("summary", null, "Recorded inventory · ", states.length), states.map((p, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, p.DisplayName, " · ", p.State)))) : /*#__PURE__*/React.createElement(React.Fragment, null, !complete && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    role: "alert"
  }, "Incomplete policy inventory. Showing ", policies.length, " readable records of ", src.rowCount, ". Missing matches are inconclusive."), /*#__PURE__*/React.createElement(CaSummary, {
    inventory,
    directory,
    users: accounts.rows
  }), /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "Policy analysis"
  }, Object.entries(tabs).map(([id, title]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    "aria-pressed": view === id,
    onClick: () => go(id)
  }, title))), view !== 'coverage' && !directoryView && previewSwitch, preview && canPreview && /*#__PURE__*/React.createElement("p", {
    role: "status",
    className: "shell-warning"
  }, "Preview includes report-only policies. Recorded states and assessment scores are unchanged."), view === 'coverage' ? /*#__PURE__*/React.createElement(CaCoverage, {
    directory,
    accounts,
    inventory,
    preview,
    previewSwitch,
    navigate,
    initial,
    showAudience,
    active,
    accountScope,
    setAccountScope,
    showUser: userId => {
      selectScope({
        userId
      });
      tab('users');
    }
  }) : directoryView ? /*#__PURE__*/React.createElement(CaDirectoryView, {
    key: view,
    model,
    directory,
    accounts,
    refresh,
    inventory,
    navigate,
    preview,
    previewSwitch,
    initial,
    view,
    showAudience,
    simulateChange,
    accountScope,
    setAccountScope
  }) : /*#__PURE__*/React.createElement(CaReviewList, {
    key: view,
    view,
    inventory,
    active,
    preview,
    navigate,
    showAudience,
    simulateChange,
    focus: route.caView === view ? route.policyId : '',
    showUser: userId => {
      selectScope({
        userId
      });
      tab('users');
    },
    showScope: s => {
      selectScope(s);
      tab('coverage');
    }
  }), /*#__PURE__*/React.createElement("details", {
    className: "card ca-help"
  }, /*#__PURE__*/React.createElement("summary", null, "How to interpret coverage and overlaps"), /*#__PURE__*/React.createElement("p", null, "Policy counts use recorded states. Enabled policies with exclusions are part of the enabled total. The account summary groups the same filtered accounts twice, by account type and by admin status. Identity assignments and sign-in conditions can narrow coverage further."), /*#__PURE__*/React.createElement("p", null, "Modern coverage counts accounts with at least one policy requiring that control across the selected scope. An exclusion from one policy can be covered by another. Select a count to see the accounts and reasons. Accounts blocked across the scope appear separately. A missing block for modern clients can be intentional. Without user assignments the grid shows the broadest policy scope for each control."), /*#__PURE__*/React.createElement("p", null, "These counts describe the recorded configuration. Conditional policies apply only in some circumstances. Optional grants allow another choice. Unresolved assignments need verification. Coverage, By user, By policy and Simulate share account type, admin status and disabled account filters. Account type comes from the directory. ", /*#__PURE__*/React.createElement("b", null, "Both"), " includes accounts whose type is unknown. Guest and external user policy conditions may still need verification. The report cannot confirm what happened during a sign-in."), /*#__PURE__*/React.createElement("p", null, "Admin status uses all recorded active tenant-wide Entra directory roles, including read-only roles and roles granted through groups. Eligible roles awaiting activation and assignments scoped to an app or administrative unit do not count. If the snapshot cannot verify admin status, the account appears only under ", /*#__PURE__*/React.createElement("b", null, "Both"), ". A new Identity assessment can refresh role data."), /*#__PURE__*/React.createElement("p", null, "For legacy clients, each account counts once per client. The report checks for an explicit block first, then for a mandatory requirement that basic authentication cannot satisfy. A limited or unresolved rule does not establish a block across the selection. ", /*#__PURE__*/React.createElement("a", {
    href: "https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-conditions#client-apps",
    target: "_blank",
    rel: "noopener noreferrer"
  }, "Microsoft’s client app guidance"), " explains basic authentication."), /*#__PURE__*/React.createElement("p", null, "Each exclusion applies within one policy. The analysis checks common client types, app IDs, platform and risk selections, and direct assignments. It treats unresolved group, role, guest, location and device conditions as possible intersections. Office 365 includes SharePoint Online. The SharePoint resource filter checks both direct and suite assignments, including exclusions. Other suite members are compared by recorded identifier. Authentication strengths count toward MFA only for recognized built-in MFA strengths or an explicit MFA requirement."), /*#__PURE__*/React.createElement("p", null, "Use ", /*#__PURE__*/React.createElement("a", {
    href: "https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool",
    target: "_blank",
    rel: "noopener noreferrer"
  }, "Entra What If"), " for a specific sign-in. Review ", /*#__PURE__*/React.createElement("a", {
    href: "https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-policies",
    target: "_blank",
    rel: "noopener noreferrer"
  }, "policy evaluation"), " before changing access."))));
}
reportViews['conditional-access'] = ConditionalAccessPage;

// One answer to "what did this run collect?" for Briefing and Details → Collection.
// A gap is always named with its section, so a routine partial source reads as a
// specific limit instead of a verdict on the whole report.
const ReportCoverage = (() => {
  const states = {
    collected: {
      label: 'Collected',
      icon: 'checkCircle'
    },
    partly: {
      label: 'Partly collected',
      icon: 'partial'
    },
    missing: {
      label: 'Not collected',
      icon: 'ban'
    },
    unlicensed: {
      label: 'Not licensed',
      icon: 'minus'
    },
    absent: {
      label: 'Not in this run',
      icon: 'minus'
    }
  };
  // Neither value was observed. NotLicensed and NotApplicable are tenant conditions.
  const unread = row => ['Unknown', 'Skipped'].includes(row.status);
  function source({
    c,
    file,
    rows,
    incomplete
  }) {
    const name = c.Collector || 'Unnamed source';
    const gaps = rows.filter(unread).length;
    const state = c.Status === 'Complete' ? incomplete ? 'partly' : rows.length && rows.every(row => row.status === 'NotLicensed') ? 'unlicensed' : 'collected' : c.Status === 'Partial' ? 'partly' : 'missing';
    const counted = state === 'partly' && gaps ? gaps + ' of ' + ReportAssessment.count(rows.length, 'check') + ' not assessed' : '';
    const detail = !['partly', 'missing'].includes(state) ? '' : String(c.Error || '').trim() ? ReportAssessment.reason(c.Error).text : c.Status === 'Complete' ? 'The source file could not be read.' : !c.Status ? 'No status was recorded.' : counted ? '' : 'No reason was recorded.';
    return {
      name,
      state,
      reason: [counted, detail].filter(Boolean).join(' · ')
    };
  }
  function sectionState(sources) {
    const has = state => sources.some(s => s.state === state);
    if (has('partly') || has('missing') && sources.some(s => s.state !== 'missing')) return 'partly';
    return has('missing') ? 'missing' : has('collected') ? 'collected' : 'unlicensed';
  }
  function project(model) {
    const {
      names,
      missing,
      optional
    } = model.collection.sections;
    const grouped = new Map();
    // Collectors arrive incomplete first. Restore the order they ran in.
    for (const item of [...ReportAssessment.collectors(model)].sort((a, b) => a.i - b.i)) {
      const id = item.c.Section || '';
      if (!grouped.has(id)) grouped.set(id, []);
      grouped.get(id).push(source(item));
    }
    const observations = [...model.findings, ...model.indicators].filter(unread);
    const sections = [...grouped].map(([id, sources]) => ({
      id,
      sources,
      label: Object.hasOwn(names, id) ? names[id] : id || 'Other sources',
      state: sectionState(sources),
      collected: sources.filter(s => s.state === 'collected'),
      gaps: sources.filter(s => s.state !== 'collected'),
      unread: id ? observations.filter(row => row.section === id) : []
    }));
    const all = sections.flatMap(s => s.sources);
    const counts = Object.fromEntries(['collected', 'partly', 'missing', 'unlicensed'].map(state => [state, all.filter(s => s.state === state).length]));
    return {
      sections,
      counts,
      total: all.length,
      unread: observations,
      missing,
      optional,
      // Older reports can record a count without naming every affected collector.
      unnamed: Math.max(0, model.collection.incompleteCollectors - counts.partly - counts.missing)
    };
  }
  function headline({
    total,
    counts,
    unnamed
  }) {
    if (!total) return unnamed ? ReportAssessment.count(unnamed, 'data source') + ' incomplete' : 'Collection details were not recorded';
    if (counts.collected === total && !unnamed) return 'Everything requested was collected';
    return counts.collected + ' of ' + ReportAssessment.count(total, 'data source') + ' collected in full';
  }
  return {
    states,
    project,
    headline
  };
})();
function CoverageState({
  state
}) {
  const {
    label,
    icon
  } = ReportCoverage.states[state];
  return /*#__PURE__*/React.createElement("span", {
    className: "coverage-state",
    "data-coverage": state
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: icon,
    size: 16
  }), label);
}

// Every section on one line each, grouped by outcome.
function CoverageGlance({
  model,
  navigate
}) {
  const coverage = useMemo(() => ReportCoverage.project(model), [model]);
  const {
    sections,
    unread,
    missing,
    unnamed
  } = coverage;
  const notes = [unnamed > 0 && coverage.total > 0 && ReportAssessment.count(unnamed, 'more incomplete source') + ' not itemized', unread.length > 0 && ReportAssessment.count(unread.length, 'check') + ' could not be assessed', model.warnings.length > 0 && 'Source notes need review'].filter(Boolean);
  const groups = ['collected', 'partly', 'missing', 'unlicensed'].map(state => [state, sections.filter(s => s.state === state).map(s => ({
    label: s.label,
    count: state === 'partly' && s.collected.length + ' of ' + s.sources.length
  }))]);
  if (sections.length) groups.push(['absent', missing.map(label => ({
    label
  }))]);
  return /*#__PURE__*/React.createElement("section", {
    className: "card coverage-glance",
    "aria-labelledby": "coverage-glance-title"
  }, /*#__PURE__*/React.createElement("div", {
    className: "coverage-heading"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h2", {
    id: "coverage-glance-title"
  }, "What was collected"), /*#__PURE__*/React.createElement("p", null, [ReportCoverage.headline(coverage), ...notes].join(' · '))), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, "View collection details ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward"
  }))), sections.length > 0 && /*#__PURE__*/React.createElement("dl", null, groups.filter(([, items]) => items.length).map(([state, items]) => /*#__PURE__*/React.createElement("div", {
    key: state
  }, /*#__PURE__*/React.createElement("dt", null, /*#__PURE__*/React.createElement(CoverageState, {
    state: state
  })), /*#__PURE__*/React.createElement("dd", null, items.map(({
    label,
    count
  }) => /*#__PURE__*/React.createElement("span", {
    key: label
  }, label, count && /*#__PURE__*/React.createElement(React.Fragment, null, ' ', /*#__PURE__*/React.createElement("small", null, count)))))))));
}

// The full account: what each section holds, what it lacks and why.
function CoverageTable({
  model,
  navigate,
  children
}) {
  const coverage = useMemo(() => ReportCoverage.project(model), [model]);
  const {
    sections,
    counts,
    total,
    missing,
    optional,
    unnamed
  } = coverage;
  const shown = Object.keys(counts).filter(state => counts[state]);
  return /*#__PURE__*/React.createElement("div", {
    className: "card coverage-detail"
  }, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, "What was collected"), /*#__PURE__*/React.createElement("h2", null, ReportCoverage.headline(coverage)), !total && /*#__PURE__*/React.createElement("p", null, "Collector status was not supplied for this assessment."), total > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "coverage-bar",
    "aria-hidden": "true"
  }, shown.map(state => /*#__PURE__*/React.createElement("span", {
    key: state,
    "data-coverage": state,
    style: {
      flexGrow: counts[state]
    }
  }))), /*#__PURE__*/React.createElement("ul", {
    className: "coverage-legend"
  }, shown.map(state => /*#__PURE__*/React.createElement("li", {
    key: state
  }, /*#__PURE__*/React.createElement(CoverageState, {
    state: state
  }), /*#__PURE__*/React.createElement("strong", null, counts[state]))))), total > 0 && unnamed > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, ReportAssessment.count(unnamed, 'more incomplete source'), " recorded without details."), total > 0 && /*#__PURE__*/React.createElement(TableWrap, null, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Section"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Result"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Collected in full"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Missing or limited"))), /*#__PURE__*/React.createElement("tbody", null, sections.map(({
    id,
    label,
    state,
    collected,
    gaps,
    unread
  }) => /*#__PURE__*/React.createElement("tr", {
    key: id
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, label), /*#__PURE__*/React.createElement("td", {
    "data-label": "Result"
  }, /*#__PURE__*/React.createElement(CoverageState, {
    state: state
  })), /*#__PURE__*/React.createElement("td", {
    "data-label": "Collected in full"
  }, collected.map(s => s.name).join(', ') || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "None")), /*#__PURE__*/React.createElement("td", {
    "data-label": "Missing or limited"
  }, gaps.length > 0 && /*#__PURE__*/React.createElement("ul", null, gaps.map((s, i) => /*#__PURE__*/React.createElement("li", {
    key: i
  }, /*#__PURE__*/React.createElement("strong", null, s.name), " ", /*#__PURE__*/React.createElement("span", {
    "data-coverage": s.state
  }, ReportCoverage.states[s.state].label), s.reason && /*#__PURE__*/React.createElement("small", null, s.reason)))), !gaps.length && !unread.length && /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Nothing"), unread.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => ReportAssessment.explore(navigate, unread, label + ' checks not assessed')
  }, "View ", ReportAssessment.count(unread.length, 'unassessed check')))))))), sections.length > 0 && missing.length > 0 && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Not in this run"), " · ", missing.join(', ')), sections.length > 0 && optional.length > 0 && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Optional sections not requested"), " · ", optional.join(', ')), children);
}

// Assessor decisions on a finding. The observed status always stays beside them.
function DecisionBadge({
  decision
}) {
  if (!decision) return null;
  return /*#__PURE__*/React.createElement("span", {
    className: "ex-decision",
    "data-state": decision.daysLeft ? 'Expiring' : decision.state
  }, ReportModel.decisionLabel(decision));
}

// Why a decision does not remove the finding from open work.
function decisionReason({
  decision: d,
  status
}) {
  if (d.type === 'AcceptedRisk' && !['Fail', 'Warning'].includes(status) && ['Expired', 'EvidenceChanged'].includes(d.state)) {
    return 'The check no longer reports a risk, so this decision is not needed.';
  }
  return {
    Expired: 'This decision has expired, so the finding is open again.',
    EvidenceChanged: ReportModel.byResult(d) ? 'The result got worse after this risk was accepted, so the finding is open again.' : 'The value changed after this risk was accepted, so the finding is open again.',
    Ambiguous: 'More than one result matches this decision, so it is not applied.',
    Future: 'This decision has not taken effect yet.',
    Ineligible: 'This decision does not apply to the current result.'
  }[d.state];
}
function DecisionNote({
  row
}) {
  const d = row.decision;
  const day = value => String(value ?? '').slice(0, 10) || '—';
  const observed = String(row.current ?? '');
  const changed = d.type === 'AcceptedRisk' && observed !== d.observedValue;
  return /*#__PURE__*/React.createElement("section", {
    className: "ex-note ex-decision-note",
    "data-state": d.daysLeft ? 'Expiring' : d.state
  }, /*#__PURE__*/React.createElement("strong", null, ReportModel.decisionNames(d).join(' · ')), decisionReason(row) && /*#__PURE__*/React.createElement("p", null, decisionReason(row)), d.daysLeft && /*#__PURE__*/React.createElement("p", null, "This decision expires in ", ReportModel.dayCount(d.daysLeft), ". Renew it before then, or the finding opens again."), d.state === 'Active' && changed && /*#__PURE__*/React.createElement("p", null, "The value has changed since this risk was accepted, but the result is no worse."), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: [['Justification', d.justification], ['Approved by', d.approvedBy], ['Evidence', d.evidence], ['Approved', day(d.approvedAt)], ['Expires', day(d.expiresAt)], ...(d.type === 'AcceptedRisk' ? [['Accepted while', ReportModel.decisionRule(d)]] : []), ...(changed ? [['Value when accepted', d.observedValue || 'Empty value'], ['Value now', observed || 'Empty value']] : [])]
  }));
}

// A white label report with brand colors carries them into its summaries.
function brandColor(name, fallback) {
  const page = globalThis.getComputedStyle?.(document.documentElement);
  return /^#[0-9a-f]{6}$/.exec(page?.getPropertyValue(name).trim())?.[0] || fallback;
}

// Each delivery format has its own data boundary. In particular, the summary does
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

  // Assessment logs have a local timestamp, while some reports use ISO.
  // Keep the recorded calendar day even when the reader is in another zone.
  function assessmentDay(model) {
    const raw = model.data.assessedAt;
    if (typeof raw !== 'string') return '';
    const match = /^(\d{4}-\d{2}-\d{2})(?:[T ](\d{2}:\d{2}:\d{2}(?:\.\d+)?)(Z|[+-]\d\d:\d\d)?)?$/.exec(raw);
    if (!match || match[1].startsWith('0000-')) return '';
    const [, day, time = '00:00:00', zone = 'Z'] = match;
    return Number.isFinite(ReportModel.decisionTime(day + 'T' + time + zone)) ? day : '';
  }
  // The summary carries no tenant details, so its name does not either.
  function summaryName(model, extension = '.html') {
    return ['Executive-Summary', assessmentDay(model)].filter(Boolean).join('-') + extension;
  }
  // Every other file identifies the tenant inside. Name it the same way, so the files of
  // two customers never look alike. Avoid "Assessment-Report" and "Compliance-Matrix":
  // the evidence package finds the original files in the assessment folder by those names.
  function fileName(model, content, extension) {
    const company = String(model.data.tenant?.[0]?.OrgDisplayName || '').normalize('NFC').replace(/[^\p{L}\p{M}\p{N}]+/gu, '-').slice(0, 40).replace(/^-+|-+$/g, '');
    return [company || 'Assessment', content, assessmentDay(model)].filter(Boolean).join('-') + extension;
  }
  function summary(model) {
    const day = assessmentDay(model);
    const {
      totals,
      collection
    } = model;
    const ratio = rate => rate.denominator ? rate.percent + '% <small>' + rate.numerator + ' of ' + rate.denominator + ' passed</small>' : 'Unavailable';
    const coverageNote = collection.state === 'Complete' ? 'Collection was complete for the selected scope.' : collection.state === 'Incomplete' ? 'Collection was incomplete. Scores reflect only the available evidence.' : 'Collection coverage could not be confirmed. Verify which services were assessed.';
    const urgent = model.open.filter(row => row.severity === 'critical').length;
    const {
      hunt,
      priorities,
      more,
      collectorGaps
    } = ReportBriefing.project(model);
    const indicators = hunt.hits.length;
    const topics = priorities.map(group => {
      const topic = BriefPriorities.publicTopic(group);
      if (!topic) return '';
      const timing = BriefPriorities.timing(group.rows);
      return '<li><b>' + topic[0] + '</b> · ' + (group.rows.length ? briefCheckCount(group.rows.length) : briefExposureCount(group.exposures.length)) + (timing && ' · ' + timing) + '<br>' + topic[1] + '</li>';
    }).join('');
    // Topics that ranked below the list, by fixed category name only.
    const also = more.map(group => BriefPriorities.publicTopic(group)?.[0]).filter(Boolean).join(', ');
    const {
      counts,
      lanes
    } = totals;
    const open = BriefPriorities.breakdown(model.open);
    const coverage = ReportModel.unassessedReasons(totals).join(' · ');
    const accent = brandColor('--brand-accent', '#08605d');
    // Only a validated day, counts, computed rates and fixed copy. Never insert tenant or collector text.
    return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + '<title>Security assessment summary</title><style>' + printMargins(model, {
      company: false
    }) + 'body{font:16px/1.5 system-ui;margin:auto;max-width:46rem;padding:clamp(1rem,4vw,3rem);color:#243b51}' + 'main{border-top:5px solid ' + brandColor('--brand-accent', '#106b68') + ';padding-top:1rem}h1,h2,b{color:#142e46}h1{font-size:2rem;line-height:1.15;margin:.5rem 0}' + 'h2{font-size:1.15rem;margin:1.3rem 0 .25rem}p{margin:.4rem 0}strong{display:block;font-size:1.65rem;color:' + accent + '}' + 'small{font-size:.88rem;font-weight:400;color:#425b70}main>small{letter-spacing:.1em;font-weight:700;color:' + accent + '}' + 'section{margin-top:1rem;padding:1rem;background:' + brandColor('--brand-soft', '#edf6f5') + ';display:grid;gap:1rem;grid-template-columns:repeat(auto-fit,minmax(min(100%,16rem),1fr))}' + 'ul{list-style:none;margin:0;padding:0}li{padding:.55rem 0;border-bottom:1px solid #d5e0e4}footer{margin-top:1rem}' + '@media print{html{font-size:12.5px}body{font-size:9.5pt;line-height:1.4;padding:0;max-width:none}main{padding-top:.6rem}h1{font-size:18pt;margin:.3rem 0}h2{margin:.7rem 0 .15rem;break-after:avoid}p{margin:.25rem 0}section{margin-top:.6rem;padding:.6rem 0;border-block:1px solid #98aeb7}li{padding:.35rem 0;break-inside:avoid}footer{margin-top:.6rem}}</style></head><body><main>' + '<small>EXECUTIVE SUMMARY · ' + (day ? 'Assessed on <time datetime="' + day + '">' + day + '</time>' : 'Assessment date unavailable') + '</small><h1>Microsoft 365 security assessment</h1>' + (model.data.reportExtras?.run?.quickScan ? '<p>Quick Scan · Critical and high severity only.</p>' : '') + (collection.sections.label ? '<p>' + collection.sections.label + '.</p>' : '') + '<p><b>' + totals.total + ' configuration ' + (totals.total === 1 ? 'check' : 'checks') + '</b><br>' + totals.scored + ' scored · ' + counts.Review + ' for manual review · ' + counts.Info + ' informational · ' + totals.unassessed + ' unassessed' + (totals.other ? ' · ' + totals.other + ' other' : '') + '</p>' + '<section><div>Observed pass rate<br><strong>' + ratio(totals.observed) + '</strong></div><div>Pass rate with reviews<br><strong>' + ratio(totals.readiness) + '</strong></div></section>' + '<p>The first rate counts passes, failures and warnings. The second includes manual reviews without counting them as passes.</p>' + '<h2>Collection coverage</h2><p>' + coverageNote + '</p>' + (collectorGaps ? '<p><b>Collectors</b> · ' + collectorGaps + '</p>' : '') + (coverage ? '<p><b>Unassessed checks</b> · ' + coverage + '</p>' : '') + '<h2>Open work</h2><p><b>' + briefCheckCount(totals.open) + ' open</b> · ' + urgent + ' rated critical' + (open ? '<br>' + open : '') + '</p><p>' + 'Now ' + lanes.now + ' · Next ' + lanes.soon + ' · Later ' + lanes.later + '</p>' + (model.elsewhere.length ? '<p>' + briefCheckCount(model.elsewhere.length) + ' for frameworks that were not chosen for this assessment ' + (model.elsewhere.length === 1 ? 'is' : 'are') + ' left out here. The pass rates still count ' + (model.elsewhere.length === 1 ? 'it' : 'them') + '.</p>' : '') + (topics ? '<h2>Where to start</h2><ul>' + topics + '</ul>' : '') + (also ? '<p><b>Also found</b> · ' + also + '</p>' : '') + (hunt.state !== 'absent' ? '<h2>Compromise indicators</h2><p>' + (hunt.state === 'inconclusive' ? 'Investigation results were inconclusive. Check collection coverage.' : indicators + ' flagged results in ' + model.indicators.length + ' indicator checks. These are potential signs, not proof of compromise. Review collection limits in the full assessment.') + '</p>' : '') + (hunt.state === 'absent' ? '<p>No compromise investigation results were included.</p>' : '') + '<h2>Next steps</h2><p>' + (indicators ? 'Review flagged activity with the security team. ' : '') + (totals.open ? 'Assign an owner to each priority. Confirm the findings, agree on changes and repeat the affected checks.' : 'Confirm the scope and review existing decisions.') + '</p><footer><small>These results reflect the selected scope at the time of assessment. They do not certify compliance.</small></footer></main></body></html>';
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
  function roadmap(model, plan = {}) {
    const preferred = ['cis-m365-v7', 'cis-m365-v6', 'nist-800-53', 'cmmc', 'nist-csf', 'iso-27001'];
    const lines = ['Lane,Setting,CheckID,Severity,Effort,Domain,Section,CurrentValue,RecommendedValue,Remediation,LearnMore,ControlRef,Owner,Ticket,Notes'];
    for (const [key, title] of [['now', 'Do Now'], ['soon', 'Do Next'], ['later', 'Later']]) {
      for (const row of model.open) {
        if (row.effectiveLane === key && !row.hidden) add(title, row);
      }
    }
    // Left out of the plan, but always listed.
    for (const row of model.elsewhere) if (!row.hidden) add('Other frameworks', row);
    function add(title, row) {
      const fw = preferred.find(k => row.fwMeta?.[k]?.controlId);
      const task = plan[row.instanceId] || {};
      lines.push([title, row.setting, row.checkId, row.severity, row.effort ?? 'medium', row.category, row.section, row.current, row.recommended, row.remediation, row.references?.[0]?.url, fw ? fw + ': ' + row.fwMeta[fw].controlId : '', task.owner, task.ticket, task.notes].map(quote).join(','));
    }
    return '\uFEFF' + lines.join('\r\n');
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
    assessmentDay,
    summary,
    summaryName,
    fileName,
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

// One row per thing a reader can take away, one button per format.
function ExportRow({
  icon,
  title,
  tag,
  children,
  actions
}) {
  return /*#__PURE__*/React.createElement("li", {
    className: "export-row"
  }, /*#__PURE__*/React.createElement("span", {
    className: "export-icon"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: icon,
    size: 20
  })), /*#__PURE__*/React.createElement("div", {
    className: "export-body"
  }, /*#__PURE__*/React.createElement("h4", null, title), children, tag), /*#__PURE__*/React.createElement("div", {
    className: "export-actions"
  }, actions));
}
function ExportPanel(props) {
  const {
    model,
    plan,
    route,
    preferences,
    navigate,
    overrides,
    sections,
    dirty,
    markSaved
  } = props;
  const {
    files,
    privateRun,
    blocked
  } = ReportDelivery.boundary(model);
  const all = useMemo(() => ReportExplore.select(model, {}, {
    filters: {}
  }), [model]);
  const matching = useMemo(() => route.view === 'explore' ? ReportExplore.select(model, route, preferences) : all, [all, model, route, preferences]);
  const filtered = matching.length > 0 && matching.length < all.length;
  const [wanted, setWanted] = useState('filtered');
  const [everyCheck, setEveryCheck] = useState(false);
  const [mappings, setMappings] = useState(false);
  const [result, setResult] = useState(null);
  const scope = filtered && wanted === 'filtered' ? matching : all;
  const full = scope === all;
  const hidden = model.findings.filter(row => row.hidden).length;
  const count = n => n.toLocaleString();
  const started = name => setResult({
    name
  });
  const failed = message => setResult({
    message
  });
  function save(name, content, mime) {
    ReportDelivery.save(name, content, mime);
    started(name);
  }
  function saveCopy(finalized) {
    try {
      const html = ReportDelivery.copyDocument(document, props, finalized);
      save(ReportDelivery.fileName(model, finalized ? 'Security-Report' : 'Working-Copy', '.html'), html);
      if (!finalized) markSaved();
    } catch {
      failed('Unable to assemble a safe copy. The original report is unchanged.');
    }
  }
  const print = (name, fill) => {
    setResult(null);
    printDocument(name, fill, failed);
  };
  const printHtml = (name, html) => print(name, doc => {
    doc.open();
    doc.write(html);
    doc.close();
  });
  const button = (title, format, onClick, disabled) => /*#__PURE__*/React.createElement("button", {
    key: format,
    className: "btn",
    disabled: disabled,
    "aria-label": format + ' · ' + title,
    onClick: onClick
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: format === 'Print / PDF' ? 'print' : 'download',
    size: 15
  }), format);
  const contents = notes => 'Private · Includes ' + (privateRun ? notes ? 'all findings, source records and your notes' : 'all findings and source records' : notes ? 'all findings and your notes' : 'all findings');
  const tag = (text, safe) => /*#__PURE__*/React.createElement("p", {
    className: safe ? 'export-tag safe' : 'export-tag'
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: safe ? 'checkCircle' : 'lock',
    size: 14
  }), text);
  const workbook = files.find(file => file.kind === 'workbook');
  const bridge = files.find(file => file.kind === 'bridge' && file.availability === 'Available');
  const original = file => ReportDelivery.original(file).then(() => started(file.fileName)).catch(() => failed('Could not verify this original file. Use the assessment folder.'));
  const companion = !blocked && !privateRun && !files.length && /^[^\\/:*?"<>|\x00-\x1f]+\.xlsx$/i.test(model.data.xlsxFileName) && model.data.xlsxFileName;
  const elsewhere = [['compliance', 'Framework mappings', {}], ['changes', 'Changes since the baseline', {}], ['assessment', 'Source tables', {
    tab: 'sources'
  }]].filter(([id]) => sections.pages[id]);
  return /*#__PURE__*/React.createElement("div", {
    className: "delivery"
  }, /*#__PURE__*/React.createElement("h2", {
    tabIndex: -1,
    "data-initial-focus": ""
  }, "Export report"), blocked && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, "Cannot save copies with unverified private content."), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "export-share"
  }, /*#__PURE__*/React.createElement("h3", {
    id: "export-share"
  }, "Share the results"), /*#__PURE__*/React.createElement("ul", null, /*#__PURE__*/React.createElement(ExportRow, {
    icon: "groups",
    title: "Client summary",
    tag: tag('Private · Names the company and its main risks'),
    actions: /*#__PURE__*/React.createElement(React.Fragment, null, button('Client summary', 'Print / PDF', () => printHtml(ReportDelivery.fileName(model, 'Client-Summary', ''), clientSummary(props))), button('Client summary', 'HTML', () => save(ReportDelivery.fileName(model, 'Client-Summary', '.html'), clientSummary(props))))
  }, /*#__PURE__*/React.createElement("p", null, "A short document to send with the full report: the top priorities, why each one matters, what to do and the next steps.")), /*#__PURE__*/React.createElement(ExportRow, {
    icon: "document",
    title: "Executive summary",
    tag: tag('No company, account or finding names', true),
    actions: /*#__PURE__*/React.createElement(React.Fragment, null, button('Executive summary', 'Print / PDF', () => printHtml(ReportDelivery.summaryName(model, ''), ReportDelivery.summary(model))), button('Executive summary', 'HTML', () => save(ReportDelivery.summaryName(model), ReportDelivery.summary(model))))
  }, /*#__PURE__*/React.createElement("p", null, "One page for leadership: pass rates, where to start and what the assessment could not see.")), /*#__PURE__*/React.createElement(ExportRow, {
    icon: "browser",
    title: "Full report to share",
    tag: tag(contents()),
    actions: button('Full report to share', 'HTML', () => saveCopy(true), blocked)
  }, /*#__PURE__*/React.createElement("p", null, "This interactive report with your decisions, timing and hidden items. Owners, tickets, notes, account reviews and SharePoint tasks are left out."), !model.data.redacted && /*#__PURE__*/React.createElement("p", null, "For people outside your organization, make a copy without names, values and records: run ", /*#__PURE__*/React.createElement("code", null, "Export-M365RedactedReport"), " in PowerShell."), hidden > 0 && /*#__PURE__*/React.createElement("p", null, hidden === 1 ? '1 hidden finding stays' : count(hidden) + ' hidden findings stay', " in the file, where a reader could recover ", hidden === 1 ? 'it' : 'them', ".")))), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "export-work"
  }, /*#__PURE__*/React.createElement("h3", {
    id: "export-work"
  }, "Keep working later"), /*#__PURE__*/React.createElement("ul", null, /*#__PURE__*/React.createElement(ExportRow, {
    icon: "save",
    title: /*#__PURE__*/React.createElement(React.Fragment, null, "Working copy", dirty && /*#__PURE__*/React.createElement("span", {
      className: "export-unsaved"
    }, "Unsaved changes")),
    tag: tag(contents(true)),
    actions: /*#__PURE__*/React.createElement("button", {
      className: dirty ? 'btn primary' : 'btn',
      disabled: blocked,
      onClick: () => saveCopy(false)
    }, /*#__PURE__*/React.createElement(ShellIcon, {
      name: "download",
      size: 15
    }), "Save working copy")
  }, /*#__PURE__*/React.createElement("p", null, "Everything, with owners, tickets, notes and display settings. Open the saved file to carry on.", dirty && ' Your changes are lost if you close this report without saving.')))), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "export-data"
  }, /*#__PURE__*/React.createElement("h3", {
    id: "export-data"
  }, "Findings and data"), /*#__PURE__*/React.createElement("ul", null, /*#__PURE__*/React.createElement(ExportRow, {
    icon: "table",
    title: "Findings",
    actions: /*#__PURE__*/React.createElement(React.Fragment, null, button('Findings', 'Print / PDF', () => print(ReportDelivery.fileName(model, full ? 'Findings' : 'Findings-Filtered', ''), doc => technicalReport(doc, props, scope, {
      full,
      everyCheck,
      mappings
    })), !scope.length), button('Findings', 'CSV', () => started(ReportExplore.download(scope, model)), !scope.length))
  }, /*#__PURE__*/React.createElement("p", null, count(scope.length), " ", scope.length === 1 ? 'check' : 'checks', " with the result, severity, current and recommended values, and how to fix each one.", hidden > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, " ", count(hidden), " hidden ", hidden === 1 ? 'finding is' : 'findings are', " left out. ", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('actions', {
      mode: 'hidden',
      layout: 'list'
    })
  }, "Review hidden findings"))), filtered && /*#__PURE__*/React.createElement("fieldset", {
    className: "export-scope"
  }, /*#__PURE__*/React.createElement("legend", {
    className: "sr"
  }, "Findings to include"), [['filtered', 'Current filter', matching], ['all', 'All findings', all]].map(([id, label, list]) => /*#__PURE__*/React.createElement("label", {
    key: id
  }, /*#__PURE__*/React.createElement("input", {
    type: "radio",
    name: "export-scope",
    value: id,
    checked: wanted === id,
    onChange: () => setWanted(id)
  }), label, " (", count(list.length), ")"))), /*#__PURE__*/React.createElement("details", {
    className: "export-options"
  }, /*#__PURE__*/React.createElement("summary", null, "PDF options"), /*#__PURE__*/React.createElement("p", null, "Open checks print in full. The rest are listed in a table."), /*#__PURE__*/React.createElement("label", null, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: everyCheck,
    onChange: e => setEveryCheck(e.target.checked)
  }), "Print every check in full"), /*#__PURE__*/React.createElement("label", null, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: mappings,
    onChange: e => setMappings(e.target.checked)
  }), "Add framework controls (many more pages)"))), /*#__PURE__*/React.createElement(ExportRow, {
    icon: "calendar",
    title: "Action plan",
    actions: button('Action plan', 'CSV', () => save(ReportDelivery.fileName(model, 'Action-Plan', '.csv'), ReportDelivery.roadmap(model, plan), 'text/csv;charset=utf-8'))
  }, /*#__PURE__*/React.createElement("p", null, "Open checks in the order to fix them, with owners, tickets, notes and steps.")), (workbook || companion) && /*#__PURE__*/React.createElement(ExportRow, {
    icon: "apps",
    title: "Compliance workbook",
    actions: companion ? /*#__PURE__*/React.createElement("a", {
      className: "btn",
      "aria-label": "Excel · Compliance workbook",
      download: companion,
      href: './' + encodeURIComponent(companion)
    }, /*#__PURE__*/React.createElement(ShellIcon, {
      name: "download",
      size: 15
    }), "Excel") : workbook.availability === 'Available' && button('Compliance workbook', 'Excel', () => original(workbook))
  }, /*#__PURE__*/React.createElement("p", null, companion ? 'Results by framework, from the assessment folder. Keep the workbook next to this report for the download to work.' : workbook.availability === 'Available' ? 'Results by framework, as created by the run. Changes made in this report are not in it.' : 'Not available: this run did not create a workbook. It needs the ImportExcel PowerShell module. The assessment log has the reason.')), bridge && /*#__PURE__*/React.createElement(ExportRow, {
    icon: "code",
    title: "Assessment data",
    actions: button('Assessment data', 'JSON', () => original(bridge))
  }, /*#__PURE__*/React.createElement("p", null, "All results as collected, for scripts and other tools."))), elsewhere.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "export-more"
  }, /*#__PURE__*/React.createElement("span", null, "Exports on other pages"), elsewhere.map(([id, label, state]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    className: "shell-link",
    onClick: () => navigate(id, state)
  }, label)))), /*#__PURE__*/React.createElement("div", {
    className: "export-status"
  }, /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, result?.name ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "checkCircle",
    size: 16
  }), /*#__PURE__*/React.createElement("span", null, "Download started: ", /*#__PURE__*/React.createElement("strong", null, result.name))) : !result && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("strong", null, "Print / PDF"), " opens your browser’s print window. Choose ", /*#__PURE__*/React.createElement("strong", null, "Save as PDF"), " there.")), result?.message && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, result.message)));
}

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
    if (!/^ENTRA-ENTAPP-0(03|08|10|11)(?:\.\d+)?$/.test(row.checkId) || typeof value !== 'string') return;
    // Microsoft's own apps are counted after a bar and named nowhere.
    const m = /^(\d+) finding\(s\): ([^|]+?)(?: \| ([^|]+))?$/.exec(value);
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
      distinct: rights.size,
      note: m[3] || ''
    };
  }

  // Why a check was not collected, or null when it was. The full reason keeps the
  // collector's wording; the short one names what could not be read and why.
  function notCollected(row) {
    if (row.outcome !== 'NotCollected') return null;
    const limits = String(row.evidence?.limitations || '').trim();
    const current = String(row.current || '').trim();
    const problem = /First problem: ([\s\S]+)$/.exec(limits)?.[1];
    const full = problem || limits.replace(/^Evidence unavailable: /, '')
    // One source reads as a sentence; several keep the recorded list.
    .replace(/^([^(;]+) \(((?:(?!\); )[\s\S])+)\)\.$/, '$1: $2') || current || 'No reason was recorded.';
    const cause = /\b40[13]\b|access denied|forbidden|unauthorized|insufficient privileges/i.test(full) ? 'access was denied' : /timed? out|timeout|\b429\b|throttl/i.test(full) ? 'the request timed out or was rate limited' : /not connected|connection failed/i.test(full) ? 'the service was not connected' : '';
    const what = /^Not evaluated: (?!collection error)(.+)$/s.exec(current)?.[1];
    let short = what ? what + (cause && ': ' + cause) : problem || (/^(Not collected|Collection failed|Not evaluated)/.test(current) || !current ? full : current);
    short = short.charAt(0).toUpperCase() + short.slice(1);
    if (short.length > 140) short = short.slice(0, 140).replace(/\s+\S*$/, '') + '…';
    return {
      short,
      full,
      permission: row.evidence?.permissionRequired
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
    const roles = records(sources, '04-Admin-Roles.csv').filter(r => r.data.RoleName === 'Global Administrator' && r.data.AssignmentType !== 'Eligible');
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
  function caReview(row) {
    if (row.status !== 'Review' || !/^CA-(MFA-ADMIN|MFA-ALL|LEGACYAUTH)-001(?:\.\d+)?$/.test(row.checkId)) return;
    const raw = decode(row.evidence?.raw);
    if (!Array.isArray(raw?.PolicyScopes)) return;
    const scopes = raw.PolicyScopes.filter(s => typeof s?.PolicyName === 'string' && s.Exclusions && Object.values(s.Exclusions).some(ids => Array.isArray(ids) && ids.length));
    if (!scopes.length) return;
    return {
      scopes,
      label: raw.ReviewReason === 'Exclusions' ? 'Review exclusions' : 'Review scope and exclusions'
    };
  }
  function details(row) {
    const e = row.evidence || {};
    const observed = present(e.observedValue) ? e.observedValue : row.current;
    const expected = present(e.expectedValue) ? e.expectedValue : row.recommended;
    const fields = [['Source', e.evidenceSource], ['Method', e.collectionMethod], ['Collected', e.evidenceTimestamp], ['Permission', e.permissionRequired], ['Confidence', e.confidence], ['Limitations', e.limitations], ['Microsoft Secure Score', row.microsoft?.title && row.microsoft.title + ': ' + ReportSecureScore.said(row.microsoft)]].filter(([, v]) => present(v));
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
  // The inventory records of the apps an app check names. Matched on application ID, never on the name.
  function apps(row, model) {
    if (typeof ReportInventory === 'undefined' || !/^ENTRA-ENTAPP-/.test(row.checkId)) return null;
    const ids = new Set([].concat(decode(row.evidence?.raw)?.AppIds || []).map(normalize).filter(Boolean));
    if (!ids.size) return null;
    const rows = ReportInventory.records(model, ReportInventory.source(model, '06b-Enterprise-Apps.csv')).rows || [];
    const ordinals = rows.filter(r => ids.has(normalize(r.AppId))).map(r => r.$ordinal);
    return ordinals.length ? {
      tab: 'enterprise-apps',
      focus: {
        ordinals,
        title: row.setting,
        from: 'From a finding'
      }
    } : null;
  }
  return {
    details,
    grants,
    text,
    present,
    related,
    caReview,
    notCollected,
    apps
  };
})();
function CaExclusionEvidence({
  review,
  model,
  navigate
}) {
  const {
    label,
    policies
  } = useMemo(() => CaAnalysis.inventory(model), [model]);
  return /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, "Policy exclusions"), review.scopes.map((s, i) => {
    const match = policies.find(p => p.id === s.PolicyId);
    const pairs = Object.entries(s.Exclusions).filter(([, ids]) => Array.isArray(ids) && ids.length).map(([kind, ids]) => [kind, ids.map(id => typeof id === 'string' && label(id) !== id ? label(id) + ' · ' + id : id)]);
    if (s.OtherGaps?.length) pairs.push(['Other scope limits', s.OtherGaps]);
    return /*#__PURE__*/React.createElement("div", {
      key: i
    }, /*#__PURE__*/React.createElement("strong", null, s.PolicyName), /*#__PURE__*/React.createElement(EvidencePairs, {
      pairs: pairs
    }), match && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => navigate('conditional-access', {
        caView: 'exclusions',
        policyId: match.id
      })
    }, "Check other policies for coverage →"));
  }));
}
function GrantComparison({
  grants
}) {
  const [byApp, select] = useState(false);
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
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("strong", null, names.length === 1 ? names[0] + (!byApp && multi ? ' only' : '') : names.length === grants.apps.length ? names.length === 2 ? 'Shared by both apps' : 'Shared by all apps' : 'Shared by ' + names.length + ' apps'), /*#__PURE__*/React.createElement("span", null, entries.length), names.length > 1 && /*#__PURE__*/React.createElement("small", null, names.join(' · '))), ReportPermissions.groups(entries).map(g => /*#__PURE__*/React.createElement(PermissionGroup, {
    key: g.kind,
    ...g
  })))), grants.note && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, grants.note, "."), /*#__PURE__*/React.createElement("p", {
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
  const review = ReportEvidence.caReview(row);
  const apps = useMemo(() => ReportEvidence.apps(row, model), [row, model]);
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
  }), review && /*#__PURE__*/React.createElement(CaExclusionEvidence, {
    review,
    model,
    navigate
  }), fields.length > 0 && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Recorded details"), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: fields
  })), hasGuide && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, "How this check works"), /*#__PURE__*/React.createElement("p", null, admin ? 'The collector checks Global Administrators against Microsoft Graph registration records for MFA and phishing-resistant methods.' : 'The collector checks service principals owned by the tenant, excluding managed identities. It resolves app role assignments and compares them with the Tier 0 permission list.'), /*#__PURE__*/React.createElement("small", null, "Check design from ", admin ? 'EntraAdminRoleChecks.ps1' : 'Get-EntAppSecurityConfig.ps1', " at 95c3f19. This run omitted the source and method.")), apps && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Apps in this result"), /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: "shell-link",
    onClick: () => navigate('inventory', apps)
  }, "Show ", apps.focus.ordinals.length === 1 ? 'this app' : 'these ' + apps.focus.ordinals.length + ' apps', " in Inventory →")), source && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Source record"), /*#__PURE__*/React.createElement("button", {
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
  }, /*#__PURE__*/React.createElement("summary", null, "Related administrator records (", related.length, ")"), /*#__PURE__*/React.createElement("p", null, "Unique matches in this assessment by object ID or user principal name. Includes registered administrators."), /*#__PURE__*/React.createElement(TableWrap, null, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", null, "Global Administrator"), /*#__PURE__*/React.createElement("th", null, "Registered"), /*#__PURE__*/React.createElement("th", null, "Method strength"))), /*#__PURE__*/React.createElement("tbody", null, related.map(({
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
    sequence: 'Timing',
    severity: 'Severity',
    framework: 'Framework',
    domain: 'Domain',
    profile: 'Profile',
    area: 'Security area',
    effort: 'Effort',
    decision: 'Decision'
  };
  const lanes = {
    now: 'Now',
    soon: 'Next',
    later: 'Later',
    elsewhere: 'Other frameworks',
    done: 'Done',
    none: '—'
  };
  const sequence = row => row.isIndicator ? 'none' : row.status === 'Pass' ? 'done' : !row.actionable ? 'none' : row.otherFrameworksOnly ? 'elsewhere' : row.effectiveLane;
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
        status: list(row.outcome),
        sequence: list(sequence(row)),
        severity: list(row.severity),
        framework,
        domain: list(row.domain),
        profile: [...new Set(meta.flatMap(([, m]) => list(m?.profiles)))],
        area: areaIds.get(row.instanceId) || [],
        effort: list(row.effort),
        decision: ReportModel.decisionNames(row.decision)
      };
      for (const [key, options] of Object.entries(values)) for (const option of options) groups[key].add(option);
      const cells = {
        status: row.outcome === 'NotCollected' ? ReportModel.resultLabel(row) : row.status,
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
    const name = (k, v) => k === 'area' ? areas.find(a => a.id === v)?.label || v : k === 'framework' ? names.get(v) || v : k === 'sequence' ? lanes[v] || v : k === 'status' ? ReportModel.statusLabel(v) : v;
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
    const text = value => value != null && typeof value === 'object' ? JSON.stringify(value) : value;
    const cell = value => {
      const v = String(value ?? '');
      return '"' + (/^\s*[=+@-]|^[\t\r\n]/.test(v) ? "'" : '') + v.replaceAll('"', '""') + '"';
    };
    // Later columns were added after the original eight. Keep them at the end.
    const extra = {
      'Current value': row => row.current,
      'Recommended value': row => row.recommended,
      'How to fix': row => row.remediation,
      Decision: row => ReportModel.decisionLabel(row.decision)
    };
    return '\uFEFF' + [[...Object.values(labels), ...Object.keys(extra)], ...entries.map(e => [...Object.keys(labels).map(k => e.cells[k]), ...Object.values(extra).map(value => text(value(e.row)))])].map(cells => cells.map(cell).join(',')).join('\r\n');
  }
  function download(entries, model) {
    const all = model.findings.filter(row => !row.hidden).length;
    const name = ReportDelivery.fileName(model, entries.length < all ? 'Findings-Filtered' : 'Findings', '.csv');
    ReportDelivery.save(name, csv(entries), 'text/csv;charset=utf-8');
    return name;
  }
  // Keep the existing CSV headings for downstream consumers.
  return {
    index,
    select,
    labels: {
      ...labels,
      controlId: 'Controls',
      sequence: 'Timing'
    },
    filterNames,
    lanes,
    sequence,
    csv,
    download
  };
})();

// Shared with the report guide.
function ResultKey() {
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Status"), " shows what the assessment found. ", /*#__PURE__*/React.createElement("strong", null, "Severity"), " describes the importance of the check, even when it passes. ", /*#__PURE__*/React.createElement("strong", null, "Timing"), " suggests when to act."), /*#__PURE__*/React.createElement("dl", null, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Pass"), /*#__PURE__*/React.createElement("dd", null, "The setting met the check.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Fail"), /*#__PURE__*/React.createElement("dd", null, "The setting fell short of the recommendation.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Warning"), /*#__PURE__*/React.createElement("dd", null, "Evaluate the potential issue in your environment.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Review"), /*#__PURE__*/React.createElement("dd", null, "Someone needs to verify the result manually.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Info"), /*#__PURE__*/React.createElement("dd", null, "Provided for context and excluded from scores.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Not collected"), /*#__PURE__*/React.createElement("dd", null, "The data for this check could not be read, so there is no result. The reason is shown with the check.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Unknown"), /*#__PURE__*/React.createElement("dd", null, "Data was read, but it was not enough to settle the result.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Accepted risk, Attested"), /*#__PURE__*/React.createElement("dd", null, "An assessor signed off this result. It leaves the open work but keeps its status and still counts in scores. If the sign-off has lapsed, the label says why.")), /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Unassessed"), /*#__PURE__*/React.createElement("dd", null, "Not collected, unknown, skipped, unlicensed or inapplicable checks are excluded from the observed pass rate."))));
}
function ResultGuide() {
  return /*#__PURE__*/React.createElement("details", {
    className: "ex-guide"
  }, /*#__PURE__*/React.createElement("summary", null, "How to read the results"), /*#__PURE__*/React.createElement(ResultKey, null));
}

// Findings and Actions are two pages under one menu entry, so both start with the same title and tabs.
function FindingsTitle({
  title,
  children
}) {
  return /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("span", {
    className: "eyebrow"
  }, "Assessment results"), /*#__PURE__*/React.createElement("h1", null, title || 'Findings')), children);
}
function FindingsTabs({
  section,
  choose
}) {
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(ResultGuide, null), /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "Findings view"
  }, Object.entries({
    findings: 'All findings',
    actions: pageLabels.actions,
    area: 'Security areas',
    domain: 'Domains'
  }).map(([key, label]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": section === key,
    onClick: () => choose(key)
  }, label))));
}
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
    }), " ", label), /*#__PURE__*/React.createElement("button", {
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

// Default widths grow with the report's text size. Widths someone has set stay as they are.
const ExploreColumn = {
  min: 80,
  max: 900,
  width: (key, scale) => Math.round((key === 'finding' ? 330 : 140) * ({
    large: 1.125,
    xlarge: 1.25
  }[scale] || 1))
};

// Drag handle on a header's right edge. While dragging, every visible column is
// frozen at its rendered width so the edge tracks the pointer exactly; the new
// widths are saved once on release. Arrow keys resize by 10px, double-click resets.
// With auto, a table without widths is laid out by the browser until its first resize.
function ExploreResizer({
  field,
  fields,
  label,
  widths,
  setWidths,
  commit,
  scale,
  auto = false
}) {
  const clamp = n => Math.round(Math.min(ExploreColumn.max, Math.max(ExploreColumn.min, n)));
  const current = widths[field] || ExploreColumn.width(field, scale);
  const rendered = handle => {
    const row = handle.closest('tr');
    return Object.fromEntries(fields.map((key, i) => [key, Math.round(row.children[i].getBoundingClientRect().width)]));
  };
  const start = e => {
    if (e.button !== 0) return;
    e.preventDefault();
    e.stopPropagation();
    const handle = e.currentTarget,
      x = e.clientX;
    const frozen = rendered(handle);
    const from = frozen[field];
    let next = frozen;
    handle.setPointerCapture?.(e.pointerId);
    const move = ev => {
      next = {
        ...frozen,
        [field]: clamp(from + ev.clientX - x)
      };
      setWidths(next);
    };
    const end = () => {
      handle.removeEventListener('pointermove', move);
      handle.removeEventListener('pointerup', end);
      handle.removeEventListener('pointercancel', end);
      document.body.classList.remove('ex-resizing');
      handle.classList.remove('is-active');
      setWidths(null);
      commit(next);
    };
    handle.addEventListener('pointermove', move);
    handle.addEventListener('pointerup', end);
    handle.addEventListener('pointercancel', end);
    document.body.classList.add('ex-resizing');
    handle.classList.add('is-active');
  };
  const key = e => {
    const by = {
      ArrowLeft: -10,
      ArrowRight: 10
    }[e.key];
    if (!by) return;
    e.preventDefault();
    const base = auto && !widths[field] ? {
      ...widths,
      ...rendered(e.currentTarget)
    } : widths;
    commit({
      ...base,
      [field]: clamp((base[field] || current) + by)
    });
  };
  const reset = () => {
    const rest = {
      ...widths
    };
    delete rest[field];
    commit(rest);
  };
  return /*#__PURE__*/React.createElement("span", {
    className: "ex-resize",
    role: "separator",
    "aria-orientation": "vertical",
    tabIndex: "0",
    "aria-label": 'Resize ' + label + ' column',
    "aria-valuenow": current,
    "aria-valuemin": ExploreColumn.min,
    "aria-valuemax": ExploreColumn.max,
    title: "Drag to resize · double-click to reset",
    onPointerDown: start,
    onKeyDown: key,
    onDoubleClick: reset,
    onClick: e => e.stopPropagation()
  });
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
  })), more > 0 && /*#__PURE__*/React.createElement("span", null, "+", more, " ", more === 1 ? 'mapping' : 'mappings'));
}
function ExplorePage(props) {
  const {
    model,
    route,
    preferences: p,
    setPreferences: update,
    navigate,
    openFinding,
    copyText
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
  const [dragWidths, setDragWidths] = React.useState(null);
  const widths = dragWidths || p.colWidths;
  const columnWidth = key => widths[key] || ExploreColumn.width(key, p.scale);
  const tableWidth = fields.reduce((n, key) => n + columnWidth(key), 0);
  const change = opts => navigate('explore', {
    ...route,
    page: 1,
    match: undefined,
    ...opts
  }, true);
  const offset = (page - 1) * size;
  const shown = usePrintPage(page - 1, size);
  const start = shown.page * shown.size;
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
  const grouped = useMemo(() => selected ? entries.filter(e => selected.has(e.row.instanceId)) : entries, [entries, route.ids]);
  const listed = useMemo(() => grouped.map(e => e.row), [grouped]);
  const section = route.section || 'findings';
  return /*#__PURE__*/React.createElement("section", {
    className: "ex-page"
  }, /*#__PURE__*/React.createElement(FindingsTitle, {
    title: route.title || route.label
  }, scoped && /*#__PURE__*/React.createElement("button", {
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
  }, "Review hidden findings")), /*#__PURE__*/React.createElement(FindingsTabs, {
    section: section,
    choose: key => key === 'actions' ? navigate('actions') : change({
      section: key
    })
  }), section !== 'findings' ? /*#__PURE__*/React.createElement(ExploreAreaGrid, {
    model,
    section,
    scoped,
    openFinding,
    entries: grouped,
    choose: value => change({
      section: 'findings',
      filters: {
        [section]: [value]
      },
      query: ''
    })
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(SetupSteps, {
    model,
    navigate,
    copyText,
    rows: listed
  }), /*#__PURE__*/React.createElement("div", {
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
    onClick: () => ReportExplore.download(rows, model)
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
    "data-print": "",
    onClick: () => toggle(key, v)
  }, name(key, v), " ×"))), /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, rows.length, " of ", scoped ? route.ids.length : entries.length, " findings"), /*#__PURE__*/React.createElement(ExploreTableSettings, props)), rows.length ? /*#__PURE__*/React.createElement(TableWrap, {
    className: "ex-results",
    tabIndex: "0",
    "aria-label": "Filtered findings",
    role: "region"
  }, /*#__PURE__*/React.createElement("table", {
    style: {
      width: tableWidth
    }
  }, /*#__PURE__*/React.createElement("colgroup", null, fields.map(key => /*#__PURE__*/React.createElement("col", {
    key: key,
    style: {
      width: columnWidth(key)
    }
  }))), /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, fields.map(key => /*#__PURE__*/React.createElement("th", {
    scope: "col",
    key: key,
    "aria-sort": p.sort?.key === key ? p.sort.dir === 'asc' ? 'ascending' : 'descending' : 'none'
  }, /*#__PURE__*/React.createElement("button", {
    onClick: () => sort(key)
  }, ReportExplore.labels[key], " ", p.sort?.key === key ? p.sort.dir === 'asc' ? '↑' : '↓' : '↕'), /*#__PURE__*/React.createElement(ExploreResizer, {
    field: key,
    fields: fields,
    label: ReportExplore.labels[key],
    widths: widths,
    scale: p.scale,
    setWidths: setDragWidths,
    commit: colWidths => update({
      colWidths
    })
  }))))), /*#__PURE__*/React.createElement("tbody", null, rows.slice(start, start + shown.size).map(({
    row,
    cells
  }, i) => /*#__PURE__*/React.createElement("tr", {
    key: row.instanceId,
    "aria-current": searching && i + start === match ? 'true' : undefined,
    "data-decided": row.decision?.state === 'Active' ? '' : undefined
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
  })), !fields.includes('status') && /*#__PURE__*/React.createElement(DecisionBadge, {
    decision: row.decision
  }), row.microsoft?.agreement === 'differs' && /*#__PURE__*/React.createElement("small", null, "Microsoft gives a different answer"), row.outcome === 'NotCollected' && /*#__PURE__*/React.createElement("small", null, ReportEvidence.notCollected(row).short), searching && /*#__PURE__*/React.createElement(ExploreMatchContext, {
    entry: rows[i + start],
    fields: fields,
    query: query
  }), /*#__PURE__*/React.createElement("button", {
    className: "ex-evidence",
    onClick: () => pageLink(row, 'evidence')
  }, ReportEvidence.caReview(row)?.label || 'Evidence', " →")) : key === 'controlId' ? /*#__PURE__*/React.createElement(ExploreControl, {
    model,
    row,
    filters,
    query,
    focus: route.focus,
    open: pageLink
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("span", {
    "data-result": key === 'status' ? row.status : undefined
  }, /*#__PURE__*/React.createElement(ExploreMatch, {
    value: key === 'status' ? ReportModel.resultLabel(row) : cells[key] || '—',
    query: query
  })), key === 'status' && /*#__PURE__*/React.createElement(DecisionBadge, {
    decision: row.decision
  }))))))))) : /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, "No matching results. Check the selected scope or reset filters."), /*#__PURE__*/React.createElement(PrintLimit, {
    total: rows.length
  }), /*#__PURE__*/React.createElement("div", {
    className: "ex-between ex-pager"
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

// Findings grouped by security area or domain. The verdicts come from the same
// rules as the Briefing (ptDeriveTile), so an area never reads differently here.
const ExploreAreas = (() => {
  const areas = {
    signin: {
      icon: 'key',
      about: 'MFA, risk policies and older sign-in methods'
    },
    admin: {
      icon: 'shield',
      about: 'Admin MFA, privileged roles and emergency accounts'
    },
    apps: {
      icon: 'apps',
      about: 'App permissions and who can approve them'
    },
    email: {
      icon: 'mail',
      about: 'SPF, DKIM, DMARC, forwarding and phishing protection'
    },
    external: {
      icon: 'globe',
      about: 'Guests, SharePoint sharing and Teams external access'
    },
    devices: {
      icon: 'devices',
      about: 'Compliance policies, enrollment and device join'
    },
    audit: {
      icon: 'records',
      about: 'Mailbox and unified audit logging'
    }
  };
  const domains = {
    'Conditional Access': 'choice',
    'Enterprise Apps': 'apps',
    'Entra ID': 'person',
    'Exchange Online': 'mail',
    Intune: 'devices',
    Defender: 'shield',
    'SharePoint & OneDrive': 'folder',
    Teams: 'groups',
    'Purview / Compliance': 'records',
    'Power BI': 'chart',
    'Power Platform': 'bolt',
    Forms: 'records',
    'Active Directory': 'building',
    Azure: 'cloud',
    'SOC 2': 'checkCircle',
    'Value Opportunity': 'chart'
  };
  const states = {
    bad: 'warning',
    warn: 'warning',
    partial: 'partial',
    missing: 'ban',
    na: 'minus',
    good: 'checkCircle'
  };
  const order = Object.keys(states);
  // Information-only results are listed apart from reviews, because nobody has to act on them.
  const results = [['Pass', 'pass', c => c.Pass], ['Fail', 'fail', c => c.Fail], ['Warning', 'warn', c => c.Warning], ['Needs review', 'review', c => c.Review], ['Info', 'info', c => c.Info], ['Not measured', 'unmeasured', (c, all) => all.unassessed + all.other]];
  const severity = tile => PT_SEV_RANK[tile.top?.severity] ?? 9;

  // A selection opened from another page covers only some checks, so tenant-wide
  // figures and areas without a selected check are left out.
  function project(model, entries, key, scoped) {
    const collected = !!model.data.collection?.collectors?.length;
    const names = [...new Set(entries.flatMap(e => e.values[key]))];
    const defs = key === 'area' ? PT_TILE_DEFS.filter(def => !scoped || names.includes(def.id)) : names.map(name => ({
      id: name,
      label: name,
      prefixes: ['']
    }));
    const tiles = defs.map(def => {
      const rows = entries.filter(e => e.values[key].includes(def.id)).map(e => e.row);
      const sections = !collected && rows.length ? [] : def.sections || [...new Set(rows.map(row => row.section).filter(Boolean))];
      const tile = ptDeriveTile({
        ...def,
        sections,
        metric: scoped ? null : def.metric
      }, {
        ...model.data,
        findings: rows
      });
      const measured = ReportModel.summarize(rows);
      const {
        open,
        observed
      } = measured;
      return {
        ...tile,
        open,
        observed,
        top: tile.gaps.find(row => row.actionable),
        ids: rows.map(row => row.instanceId),
        parts: results.map(([label, id, count]) => ({
          label,
          id,
          count: count(measured.counts, measured)
        })).filter(part => part.count),
        icon: (key === 'area' ? areas[def.id]?.icon : domains[def.id]) || 'folder',
        about: key === 'area' ? areas[def.id]?.about : null
      };
    });
    // Nothing to show when no area holds a result.
    return tiles.some(tile => tile.total) ? tiles.sort((a, b) => order.indexOf(a.state) - order.indexOf(b.state) || severity(a) - severity(b) || b.open - a.open || a.label.localeCompare(b.label)) : [];
  }
  function notes(tile) {
    if (!tile.total) return [];
    return [tile.missingSections.length && tile.missingSections.join(' and ') + ' not run', tile.incomplete.length && tile.incomplete.length + (tile.incomplete.length === 1 ? ' source' : ' sources') + ' incomplete'].filter(Boolean);
  }
  return {
    project,
    notes,
    states,
    order
  };
})();
function ExploreAreaCard({
  tile,
  select,
  openFinding
}) {
  const {
    parts,
    observed,
    metric,
    top
  } = tile;
  const notes = ExploreAreas.notes(tile);
  return /*#__PURE__*/React.createElement("article", {
    className: "card area-card",
    "data-state": tile.state
  }, /*#__PURE__*/React.createElement("header", null, /*#__PURE__*/React.createElement("span", {
    className: "area-icon"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: tile.icon,
    size: 22
  })), /*#__PURE__*/React.createElement("h2", null, tile.total ? /*#__PURE__*/React.createElement("button", {
    className: "area-open",
    onClick: select
  }, tile.label) : tile.label), /*#__PURE__*/React.createElement("span", {
    className: "area-state"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: ExploreAreas.states[tile.state],
    size: 15
  }), tile.verdict)), tile.about && /*#__PURE__*/React.createElement("p", {
    className: "area-about"
  }, tile.about), tile.reason && /*#__PURE__*/React.createElement("p", null, tile.reason), tile.total > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "area-score"
  }, observed.denominator > 0 && /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("strong", null, observed.percent, "%"), " passing"), /*#__PURE__*/React.createElement("span", null, tile.open ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("b", null, tile.open), " open of ", tile.total) : tile.total + (tile.total === 1 ? ' finding' : ' findings') + ', none open')), /*#__PURE__*/React.createElement("div", {
    className: "area-bar",
    "aria-hidden": "true"
  }, parts.map(({
    id,
    count
  }) => /*#__PURE__*/React.createElement("span", {
    key: id,
    "data-part": id,
    style: {
      flexGrow: count
    }
  }))), /*#__PURE__*/React.createElement("ul", {
    className: "area-legend"
  }, parts.map(({
    label,
    id,
    count
  }) => /*#__PURE__*/React.createElement("li", {
    key: id,
    "data-part": id
  }, /*#__PURE__*/React.createElement("b", null, count), " ", label)))), metric && /*#__PURE__*/React.createElement("p", {
    className: "area-metric"
  }, /*#__PURE__*/React.createElement("b", {
    "data-bad": metric.bad || undefined
  }, metric.value), " ", metric.unit), top && /*#__PURE__*/React.createElement("button", {
    className: "area-top",
    onClick: () => openFinding(top.instanceId, 'finding', tile.ids)
  }, /*#__PURE__*/React.createElement("span", null, "Top issue", top.severity && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", /*#__PURE__*/React.createElement("b", {
    "data-severity": top.severity
  }, top.severity))), /*#__PURE__*/React.createElement("span", null, top.setting || top.checkId), /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 16
  })), (tile.total > 0 || notes.length > 0) && /*#__PURE__*/React.createElement("footer", null, /*#__PURE__*/React.createElement("span", null, notes.join(' · ')), tile.total > 0 && /*#__PURE__*/React.createElement("span", {
    className: "area-more",
    "aria-hidden": "true"
  }, "View findings ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  }))));
}
function ExploreAreaGrid({
  model,
  entries,
  section,
  scoped,
  choose,
  openFinding
}) {
  const tiles = useMemo(() => ExploreAreas.project(model, entries, section, scoped), [model, entries, section, scoped]);
  if (!tiles.length) return /*#__PURE__*/React.createElement("p", null, "No ", section, " groups for the collected checks.");
  const tally = ExploreAreas.order.map(state => tiles.filter(tile => tile.state === state)).filter(list => list.length);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("ul", {
    className: "area-tally",
    "aria-label": section === 'area' ? 'Security areas by status' : 'Domains by status'
  }, tally.map(list => /*#__PURE__*/React.createElement("li", {
    key: list[0].state,
    "data-state": list[0].state
  }, /*#__PURE__*/React.createElement("span", {
    className: "area-state"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: ExploreAreas.states[list[0].state],
    size: 16
  }), /*#__PURE__*/React.createElement("b", null, list.length), " ", list[0].verdict))), /*#__PURE__*/React.createElement("li", {
    className: "muted"
  }, "Most urgent first")), /*#__PURE__*/React.createElement("div", {
    className: "area-grid"
  }, tiles.map(tile => /*#__PURE__*/React.createElement(ExploreAreaCard, {
    key: tile.id,
    tile: tile,
    select: () => choose(tile.id),
    openFinding: openFinding
  }))));
}

// Exposures that start from the devices Intune manages. Exposures.jsx builds the list
// and hands over its helpers, so every rule states a fact the same way.
const ReportDeviceExposures = ({
  lower,
  yes,
  plural,
  joined,
  staleDays,
  fact,
  inventory,
  entry,
  activity
}) => {
  // The person a device is assigned to decides which policies and apps it gets.
  function deviceUsers(f) {
    if (!f.devices.rows?.length || !f.users.rows) return null;
    const users = new Map(f.users.rows.map(r => [lower(r.UserPrincipalName), r]));
    const roleOf = ReportReach.roles(f.model);
    const found = f.devices.rows.map(d => {
      const user = users.get(lower(d.UserPrincipalName));
      if (!d.UserPrincipalName) return {
        d,
        nobody: !d.UserDisplayName
      };
      if (!user) return {
        d,
        gone: true
      };
      if (!yes(user.AccountEnabled)) return {
        d,
        user,
        off: true
      };
      const idle = activity(f, user);
      return {
        d,
        user,
        idle: idle > staleDays && idle,
        admin: roleOf(user).admin,
        unlicensed: ReportInventory.num(user.LicenseCount) === 0
      };
    });
    const reasons = [['admin', 'to an administrator account', x => 'Administrator: ' + x.admin], ['off', 'to a disabled account', () => 'Disabled account'], ['gone', 'to an account that no longer exists', () => 'Account no longer exists'], ['idle', 'to an account with no sign-in in ' + staleDays + ' days', x => x.idle === Infinity ? 'Never signed in' : 'Last sign-in ' + x.idle + ' days ago'], ['unlicensed', 'to an account with no license', () => 'No license'], ['nobody', 'to nobody', () => 'No user recorded']];
    const flagged = found.filter(x => reasons.some(([key]) => x[key]));
    if (!flagged.length) return null;
    const parts = reasons.map(([key, text]) => [found.filter(x => x[key]), text]).filter(([list]) => list.length);
    const serious = flagged.some(x => x.admin || x.off || x.gone || x.idle);
    return {
      id: 'device-users',
      area: 'devices',
      level: serious ? 'medium' : 'low',
      count: flagged.length,
      sentence: flagged.length + ' of ' + plural(found.length, 'managed device') + (flagged.length === 1 ? ' is' : ' are') + ' assigned to an account that needs a second look, or to nobody.',
      chain: parts.map(([list, text]) => fact(plural(list.length, 'device is', 'devices are') + ' assigned ' + text + '.', null, f.devices.src, inventory('devices', list.map(x => x.d), 'Devices assigned ' + text))),
      whoLabel: 'Devices',
      clear: '',
      who: reasons.flatMap(([key]) => flagged.filter(x => reasons.find(([k]) => x[k])[0] === key)).map(x => entry(x.d.DeviceName || 'Unnamed device', [x.d.UserDisplayName || x.d.UserPrincipalName, ...reasons.filter(([key]) => x[key]).map(([,, text]) => text(x))], 'devices', x.d)),
      fix: 'Retire devices that nobody uses and reassign the others to the person who has them. Administrators should use a separate everyday account on their own device.',
      certainty: f.roles.rows ? 'Proven' : 'Likely',
      note: [!f.roles.rows && 'Admin roles are not in this run, so administrator accounts cannot be told apart.', parts.some(([, text]) => text === 'to nobody') && 'Shared and kiosk devices often have no user by design.'].filter(Boolean).join(' ')
    };
  }

  // The settings that most devices fail. One device can fail several, so the counts
  // overlap. The same setting can come once for each platform.
  function failingSettings(rows) {
    const totals = new Map();
    for (const row of rows || []) {
      const count = ReportInventory.num(row.NotCompliant) || 0;
      if (count) totals.set(row.Setting, (totals.get(row.Setting) || 0) + count);
    }
    return [...totals].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
  }

  // Secure Score writes "3/120 exposed device(s)" on each item that Defender for Endpoint measures.
  const defenderDevices = rows => Math.max(0, ...(rows || []).filter(r => /^scid_/i.test(r.ActionName)).map(r => Number(/\/(\d+) exposed device/.exec(ReportAssessment.text(r.ImplementationStatus))?.[1] || 0)));
  function compliance(f) {
    const required = f.check('CA-DEVICE-001');
    if (!f.devices.rows?.length || required?.status !== 'Fail') return null;
    const total = f.devices.rows.length;
    const failing = f.devices.rows.filter(d => /^noncompliant$/i.test(d.ComplianceState));
    if (failing.length * 2 < total) return null;
    const settings = failingSettings(f.complianceSettings.rows).slice(0, 3);
    const [top] = settings;
    const seen = defenderDevices(f.scoreActions.rows);
    return {
      id: 'compliance',
      area: 'devices',
      level: failing.length * 4 >= total * 3 ? 'high' : 'medium',
      count: failing.length,
      sentence: failing.length + ' of ' + plural(total, 'managed device') + (failing.length === 1 ? ' is' : ' are') + ' not compliant, and no sign-in policy depends on compliance.' + (top ? ' Most often they fail “' + top[0] + '”.' : ''),
      chain: [fact(failing.length + ' of ' + total + ' devices report as not compliant.', null, f.devices.src, inventory('devices', failing, 'Devices that are not compliant')), top && fact('The settings that fail most are ' + joined(settings.map(([name, count]) => '“' + name + '” (' + plural(count, 'device') + ')')) + '.', null, f.complianceSettings.src), fact('No Conditional Access policy requires a compliant device.', required), seen > total && fact('Defender for Endpoint sees at least ' + plural(seen, 'device') + ', and Intune manages ' + total + '. The others have no compliance result at all.', null, f.scoreActions.src)].filter(Boolean),
      who: failing.filter(d => d.DeviceName).map(d => entry(d.DeviceName, [d.UserDisplayName && 'Used by ' + d.UserDisplayName], 'devices', d)),
      whoLabel: 'Devices',
      clear: 'No user recorded',
      fix: (top ? 'Start with “' + top[0] + '”: correct the devices, or the policy if healthy devices fail it.' : 'Correct the compliance policy until healthy devices pass.') + ' Then require a compliant device at sign-in, starting in report-only mode.',
      certainty: 'Proven',
      note: top ? 'A device can fail more than one setting, so the counts overlap.' : 'This run has no counts for each compliance setting, so the cause is not known.'
    };
  }
  return {
    compliance,
    deviceUsers
  };
};

// An exposure joins facts from several collectors into one statement a reader
// can act on. Each rule needs every fact it names: a missing source lowers the
// certainty or drops the exposure, and never fills a gap with a guess.
// Names appear only in this private report, never in the public brief.
const ReportExposures = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const yes = v => /^true$/i.test(ReportAssessment.text(v).trim());
  const split = v => ReportAssessment.text(v).split(/[;,]/).map(s => s.trim().toLowerCase()).filter(Boolean);
  const plural = (n, one, many = one + 's') => n + ' ' + (n === 1 ? one : many);
  const joined = parts => parts.length < 3 ? parts.join(' and ') : parts.slice(0, -1).join(', ') + ' and ' + parts.at(-1);
  const levels = ['critical', 'high', 'medium', 'low'];
  const legacyClients = ['other', 'exchangeActiveSync'];
  const staleDays = 90;
  function json(value) {
    for (let i = 0; i < 2 && typeof value === 'string'; i++) {
      try {
        value = JSON.parse(value);
      } catch {
        return null;
      }
    }
    return value && typeof value === 'object' ? value : null;
  }
  // One read of everything the rules join. Absent sources stay undefined.
  function facts(model) {
    const read = file => {
      const src = ReportInventory.source(model, file);
      return {
        src,
        rows: ReportInventory.records(model, src).rows
      };
    };
    const byBase = new Map();
    for (const row of model.findings) {
      const id = ptBaseId(row.checkId);
      if (id && !byBase.has(id)) byBase.set(id, row);
    }
    const table = Object.fromEntries([['users', '27-User-Inventory.csv'], ['mfa', '03-MFA-Report.csv'], ['roles', '04-Admin-Roles.csv'], ['policies', '05-Conditional-Access.csv'], ['audience', '05b-CA-User-Assignments.csv'], ['mailboxes', '28-Mailbox-Inventory.csv'], ['devices', '13-Device-Summary.csv'], ['tenant', '01-Tenant-Info.csv'], ['complianceSettings', '14b-Compliance-Settings.csv'], ['scoreActions', '17-Improvement-Actions.csv'], ['outside', '11d-Outside-Activity.csv'], ['access', '11c-Mailbox-Permissions.csv'], ['groups', '29-Group-Inventory.csv']].map(([key, file]) => [key, read(file)]));
    const policies = (table.policies.rows || []).filter(p => /^enabled$/i.test(p.State)).map(p => ({
      name: p.DisplayName,
      detail: json(p.PolicyDetails)
    })).filter(p => p.detail);
    return {
      model,
      ...table,
      enabled: policies,
      check: id => byBase.get(id) || null,
      status: id => byBase.get(id)?.status || null,
      asOf: ReportInventory.asOf(model)
    };
  }
  // A fact opens its finding, or else exactly the inventory records it counts.
  // The source table is the last resort: it shows every row, not the ones that matter.
  const fact = (text, row, src, records) => ({
    text,
    findingId: row?.instanceId || null,
    sourceId: !row && src ? src.sourceId : null,
    records: !row && records?.ordinals.length ? records : null
  });
  const inventory = (tab, rows, title) => ({
    tab,
    ordinals: rows.map(r => r.$ordinal).filter(Boolean),
    title
  });
  const person = row => row.DisplayName || row.UserDisplayName || row.UserPrincipalName;
  // One line per account, mailbox or device: its name, why it is listed and its own record.
  const entry = (name, reasons, tab, row) => {
    const rows = [].concat(row || []).filter(Boolean);
    const records = inventory(tab, rows, name);
    return {
      name,
      reasons: reasons.filter(Boolean),
      records: records.ordinals.length ? records : null
    };
  };
  const has = (list, value) => (list || []).some(x => lower(x) === value);
  // Whether a policy applies to an account, or leaves it out. The row lists the account's groups and roles.
  const listed = (row, direct, groups, roles) => has(direct, lower(row.ObjectId)) || split(row.GroupIds).some(g => has(groups, g)) || split(row.RoleIds).some(r => has(roles, r));
  const included = (a, row) => has(a.includeUsers, 'all') || listed(row, a.includeUsers, a.includeGroups, a.includeRoles);
  const excluded = (a, row) => listed(row, a.excludeUsers, a.excludeGroups, a.excludeRoles);

  // Accounts that an enabled policy asks for MFA, whatever its other conditions.
  // Risk-only policies are left out: they act on a flagged sign-in, not on every one.
  function policyCovered(f) {
    const members = f.audience.rows;
    // Without the policy list, a group-scoped MFA policy cannot be ruled out.
    if (!f.policies.rows) return {
      ids: new Set(),
      known: false
    };
    const mfa = f.enabled.filter(({
      detail: d
    }) => ((d.controls || []).includes('mfa') || d.strengthRequirement) && !(d.signInRisk || []).length && !(d.userRisk || []).length);
    if (!mfa.length) return {
      ids: new Set(),
      known: true
    };
    const users = (members || []).filter(r => /^user$/i.test(r.RecordType));
    const ids = new Set();
    let known = true;
    for (const {
      detail: d
    } of mfa) {
      const a = d.assignments || {};
      const grouped = [a.includeGroups, a.includeRoles, a.excludeGroups, a.excludeRoles].some(l => (l || []).length);
      if (grouped && !members) {
        known = false;
        continue;
      }
      if (has(a.includeUsers, 'all') && !members) {
        known = false;
        continue;
      }
      for (const row of users) if (included(a, row) && !excluded(a, row)) ids.add(lower(row.ObjectId));
      for (const id of a.includeUsers || []) if (!members) ids.add(lower(id));
    }
    return {
      ids,
      known
    };
  }
  function passwordOnly(f) {
    const all = f.check('CA-MFA-ALL-001');
    if (!all || all.status !== 'Fail') return null;
    if (/^true/i.test(lower(f.check('ENTRA-SECDEFAULT-001')?.current))) return null;
    const enabled = f.users.rows ? f.users.rows.filter(r => yes(r.AccountEnabled)) : null;
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    if (!enabled || !f.mfa.rows) return null;
    const perUser = f.check('ENTRA-PERUSER-001');
    const saved = json(perUser?.evidence?.raw);
    const listed = perUser?.status === 'Pass' ? [] : Array.isArray(saved?.accounts) ? saved.accounts : null;
    const complete = !!listed && (perUser.status === 'Pass' || saved.unread === 0 && saved.total === listed.length);
    const enforced = new Set((listed || []).map(a => lower(a.upn)));
    const covered = policyCovered(f);
    const unregistered = r => /^false$/i.test(reg.get(lower(r.UserPrincipalName))?.IsMfaRegistered || '');
    // Directory sync, Exchange health and Bookings accounts belong to nobody.
    const system = ReportInventory.systemAccounts(f.model);
    // Another organization signs a guest in, so this tenant cannot tell whether a password is enough.
    const guest = r => /^guest$/i.test(r.UserType) || /#ext#/i.test(r.UserPrincipalName);
    const owned = enabled.filter(r => !system(r.UserPrincipalName));
    const people = owned.filter(r => !guest(r));
    const open = people.filter(r => !covered.ids.has(lower(r.ObjectId)) && !enforced.has(lower(r.UserPrincipalName)));
    // Without the full per-user list, only accounts with no method are certain.
    const who = complete ? open : open.filter(unregistered);
    if (!who.length) return null;
    const roles = new Set((f.roles.rows || []).map(r => lower(r.MemberUPN)).filter(Boolean));
    const admins = who.filter(r => roles.has(lower(r.UserPrincipalName)));
    const rank = r => [roles.has(lower(r.UserPrincipalName)) ? 0 : 1, ReportInventory.num(r.LicenseCount) > 0 ? 0 : 1];
    who.sort((a, b) => rank(a)[0] - rank(b)[0] || rank(a)[1] - rank(b)[1] || ReportInventory.collator.compare(person(a), person(b)));
    const proven = complete && covered.known;
    const chain = [fact('No Conditional Access policy requires MFA for all users.', all)];
    if (perUser) chain.push(fact(perUser.status === 'Pass' ? 'Legacy per-user MFA is off for every account.' : listed ? 'Legacy per-user MFA covers ' + enforced.size + ' of ' + plural(people.length, 'enabled account') + '.' : 'Legacy per-user MFA is on for some accounts, and this run did not save the full list.', perUser));
    const bare = who.filter(unregistered);
    chain.push(fact(bare.length + ' of these accounts ' + (bare.length === 1 ? 'has' : 'have') + ' no MFA method registered.', null, f.mfa.src, inventory('users', bare, 'Accounts with no MFA method registered')));
    if (admins.length) chain.push(fact(plural(admins.length, 'holds', 'hold') + ' an administrator role.', null, f.roles.src, inventory('users', admins, 'Administrators who can sign in with only a password')));
    return {
      id: 'password-only',
      area: 'signin',
      level: admins.length ? 'critical' : 'high',
      count: who.length,
      sentence: (proven ? '' : 'At least ') + plural(who.length, 'enabled account') + ' can sign in with only a password.',
      chain,
      whoLabel: 'Accounts',
      clear: 'MFA not required at sign-in',
      who: who.map(r => entry(person(r), [roles.has(lower(r.UserPrincipalName)) && 'Administrator', unregistered(r) && 'No MFA method registered'], 'users', r)),
      fix: 'Require MFA for all users with one Conditional Access policy, excluding two emergency access accounts. Then turn off per-user MFA.',
      certainty: proven ? 'Proven' : 'Likely',
      note: [proven ? '' : !complete ? 'The full per-user MFA list is not in this run, so only accounts with no MFA method are counted.' : 'Conditional Access policies or their group membership are not in this run, so coverage may differ.', enabled.length > owned.length ? plural(enabled.length - owned.length, 'system account') + ' left out.' : '', owned.length > people.length ? plural(owned.length - people.length, 'guest') + ' left out, because another organization signs them in.' : ''].filter(Boolean).join(' ')
    };
  }
  function administrators(f) {
    if (!f.roles.rows) return null;
    const admins = f.roles.rows.filter(r => /^global administrator$/i.test(r.RoleName) && /^user$/i.test(r.MemberType || 'User') && !/^eligible$/i.test(r.AssignmentType || ''));
    if (!admins.length) return null;
    const users = new Map((f.users.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const idle = r => {
      const row = users.get(lower(r.MemberUPN));
      if (!row || !yes(row.AccountEnabled) || /^unavailable$/i.test(row.SignInDataStatus)) return null;
      const last = ReportInventory.time(row.LastSignInDateTime);
      return last == null ? Infinity : Math.floor((f.asOf - last) / ReportInventory.day);
    };
    const unseen = r => ReportInventory.time(users.get(lower(r.MemberUPN)).LastActivityDateTime) == null;
    // An emergency account is meant to stay unused, so a quiet one is no finding.
    const saved = ReportReach.json(f.check('ENTRA-BREAKGLASS-001')?.evidence?.raw);
    const emergency = new Set([].concat(saved?.Accounts || []).filter(Boolean).map(a => lower(a.UserPrincipalName)));
    const spare = r => emergency.has(lower(r.MemberUPN));
    const synced = admins.filter(r => yes(r.OnPremisesSyncEnabled));
    const stale = admins.filter(r => !spare(r)).map(r => [r, idle(r)]).filter(([, days]) => days != null && days > staleDays);
    const never = stale.filter(([r, days]) => days === Infinity && unseen(r)),
      lapsed = stale.filter(s => !never.includes(s));
    // Text messages and phone calls can be intercepted, and a missing method leaves only the password.
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const method = r => {
      const row = reg.get(lower(r.MemberUPN));
      return !row || /^false$/i.test(users.get(lower(r.MemberUPN))?.AccountEnabled || '') ? '' : /^false$/i.test(row.IsMfaRegistered) ? 'none' : /^weak$/i.test(row.MfaStrength) ? 'weak' : '';
    };
    const weak = admins.filter(method);
    if (!synced.length && !stale.length && !weak.length) return null;
    const pim = f.check('ENTRA-PIM-001');
    const permanent = pim?.status === 'Fail';
    const name = r => r.MemberDisplayName || r.MemberUPN;
    const parts = [];
    if (synced.length) parts.push(plural(synced.length, 'is', 'are') + ' controlled by on-premises Active Directory');
    if (never.length) parts.push(plural(never.length, 'has', 'have') + ' never signed in');
    if (lapsed.length) parts.push(plural(lapsed.length, 'has', 'have') + ' not signed in interactively for ' + (lapsed.length > 1 || lapsed[0][1] === Infinity ? 'more than ' + staleDays : lapsed[0][1]) + ' days');
    if (weak.length) parts.push(plural(weak.length, 'has', 'have') + ' no MFA method stronger than a text message or phone call');
    const chain = [fact(plural(admins.length, 'user account holds', 'user accounts hold') + ' Global Administrator' + (permanent ? ', all permanently.' : '.'), permanent ? pim : null, f.roles.src, inventory('roles', admins, 'Global Administrators'))];
    if (synced.length) chain.push(fact(plural(synced.length, 'is', 'are') + ' synced from on-premises Active Directory. Whoever controls that directory controls ' + (synced.length === 1 ? 'this account.' : 'these accounts.'), f.check('ENTRA-CLOUDADMIN-001'), f.roles.src, inventory('roles', synced, 'Global Administrators synced from on-premises Active Directory')));
    if (stale.length) chain.push(fact(plural(stale.length, 'has', 'have') + (lapsed.length ? ' no interactive sign-in in the ' + staleDays + ' days before this assessment' + (never.length ? '. Of these, ' + never.length + ' never signed in.' : '.') : ' never signed in.'), null, f.users.src, inventory('users', stale.map(([r]) => users.get(lower(r.MemberUPN))), 'Global Administrators with no interactive sign-in in over ' + staleDays + ' days')));
    if (weak.length) chain.push(fact(plural(weak.length, 'has', 'have') + ' no MFA method, or only text message, phone call or email codes.', null, f.mfa.src, users.size ? inventory('users', weak.map(r => users.get(lower(r.MemberUPN))).filter(Boolean), 'Global Administrators with weak or no MFA methods') : null));
    const unused = new Map(stale);
    const reasons = r => [yes(r.OnPremisesSyncEnabled) && 'Controlled by on-premises Active Directory', spare(r) && 'Emergency access account', unused.has(r) && (never.some(([a]) => a === r) ? 'Never signed in' : unused.get(r) === Infinity ? 'No interactive sign-in recorded' : 'Last interactive sign-in ' + unused.get(r) + ' days ago'), method(r) === 'none' ? 'No MFA method registered' : method(r) === 'weak' && 'Only text message, phone call or email codes'];
    const who = admins.map(r => {
      const row = users.get(lower(r.MemberUPN));
      return entry(name(r), reasons(r), row ? 'users' : 'roles', row || r);
    }).sort((a, b) => b.reasons.length - a.reasons.length);
    return {
      id: 'administrators',
      area: 'admin',
      level: 'critical',
      count: new Set([...synced, ...stale.map(([r]) => r), ...weak]).size,
      sentence: 'Of ' + plural(admins.length, 'Global Administrator') + ', ' + joined(parts) + '.',
      chain,
      who,
      whoLabel: 'Global Administrators',
      clear: 'No sync, sign-in or MFA method issue found',
      fix: 'Keep Global Administrator on cloud-only accounts used for nothing else, sign in to them with a passkey or security key, make the role eligible through PIM, and remove it from accounts nobody uses.',
      certainty: 'Proven',
      note: admins.some(spare) ? 'Emergency access accounts are not counted as unused, because they are for emergencies only.' : ''
    };
  }

  // Exchange Online, by itself or as part of Office 365 or of every app.
  const mailApps = ['all', 'office365', '00000002-0000-0ff1-ce00-000000000000'];
  // A block that also needs a place, a risk level, a device type or another condition leaves older sign-in open the rest of the time.
  const blocksMail = d => has(d.controls, 'block') && ![d.locations, d.excludeLocations, d.signInRisk, d.userRisk, d.platforms, d.excludePlatforms].some(l => l?.length) && !Object.keys(d.restrictions || {}).length && mailApps.some(app => has(d.includeApps, app)) && !mailApps.some(app => has(d.excludeApps, app));
  function legacyMail(f) {
    const general = f.enabled.filter(({
      detail: d
    }) => blocksMail(d));
    const members = new Map((f.audience.rows || []).filter(r => /^user$/i.test(r.RecordType)).map(r => [lower(r.ObjectId), r]));
    const users = new Map((f.users.rows || []).map(r => [lower(r.ObjectId), r]));
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const exempt = new Map(),
      blocks = [];
    // An account is exempt only when no other policy blocks the same kind of client for it.
    for (const client of legacyClients) {
      const covering = general.filter(({
        detail: d
      }) => has(d.clients, client.toLowerCase()) || has(d.clients, 'all'));
      for (const policy of covering.filter(({
        detail: d
      }) => has(d.clients, client.toLowerCase()))) {
        const a = policy.detail.assignments || {};
        const named = (a.excludeUsers || []).map(id => members.get(lower(id)) || {
          ObjectId: id
        });
        for (const account of new Set([...members.values(), ...named])) {
          const id = lower(account.ObjectId);
          if (!included(a, account) && !named.includes(account) || !excluded(a, account)) continue;
          if (covering.some(({
            detail: d
          }) => included(d.assignments || {}, account) && !excluded(d.assignments || {}, account))) continue;
          const row = users.get(id);
          const label = (policy.detail.labels || []).find(l => lower(l.id) === id)?.name;
          // A guest has no mailbox here to sign in to.
          if (row ? !yes(row.AccountEnabled) || /^guest$/i.test(row.UserType) : f.users.rows || !label) continue;
          exempt.set(id, row || {
            DisplayName: label,
            UserPrincipalName: label
          });
          if (!blocks.includes(policy)) blocks.push(policy);
        }
      }
    }
    if (!exempt.size) return null;
    const rows = [...exempt.values()];
    const bare = rows.filter(r => /^false$/i.test(reg.get(lower(r.UserPrincipalName))?.IsMfaRegistered || ''));
    const smtp = f.check('EXO-AUTH-002');
    const chain = [fact((blocks.length === 1 ? 'The policy that blocks older sign-in methods excludes ' : 'The policies that block older sign-in methods exclude ') + plural(rows.length, 'enabled account') + ': ' + blocks.map(b => b.name).join(', ') + '.', f.check('CA-LEGACYAUTH-001'), f.policies.src)];
    if (f.mfa.rows && bare.length) chain.push(fact((rows.length === 1 ? 'This account has' : bare.length + ' of them ' + (bare.length === 1 ? 'has' : 'have')) + ' no MFA method registered.', null, f.mfa.src, inventory('users', bare.filter(r => r.$ordinal), 'Exempt accounts with no MFA method registered')));
    if (smtp?.status === 'Fail') chain.push(fact('SMTP sign-in with a password is switched on for the whole organization.', smtp));
    return {
      id: 'legacy-mail',
      area: 'signin',
      level: bare.length ? 'high' : 'medium',
      count: rows.length,
      sentence: plural(rows.length, 'account is', 'accounts are') + ' exempt from the block on older mail sign-in' + (bare.length && rows.length === 1 ? ' and has no MFA.' : bare.length ? ', and ' + (bare.length === rows.length ? 'none' : 'only ' + (rows.length - bare.length)) + ' of them ' + (rows.length - bare.length === 1 ? 'has' : 'have') + ' MFA.' : '.'),
      chain,
      whoLabel: 'Exempt accounts',
      clear: 'Can use older sign-in methods',
      who: rows.map(r => entry(person(r), [bare.includes(r) && 'No MFA method registered'], 'users', r.$ordinal && r)),
      fix: 'Move the devices and apps that send mail to modern authentication or a mail relay connector, remove the exclusions, then turn off SMTP sign-in for the organization.',
      certainty: f.users.rows && f.mfa.rows ? 'Proven' : 'Likely',
      note: f.users.rows ? '' : 'The user inventory is not in this run, so disabled accounts cannot be told apart.'
    };
  }

  // What the message trace and the audit log recorded as leaving. A Coverage row
  // says how much of the period was read, so partial data is never called complete.
  const outside = (f, type) => (f.outside.rows || []).filter(r => r.RecordType === type);
  const amount = (row, key) => ReportInventory.num(row[key]) || 0;
  const total = (rows, key) => rows.reduce((n, r) => n + amount(r, key), 0);
  const partial = (f, activity) => outside(f, 'Coverage').some(r => r.Activity === activity && r.State !== 'Complete') ? 'Part of this activity could not be read, so there may be more.' : '';
  const on = value => ReportInventory.date(value);
  const newest = rows => [...rows].sort((a, b) => (ReportInventory.time(b.LastSeen) ?? 0) - (ReportInventory.time(a.LastSeen) ?? 0));
  const delivery = row => !row || !['Recorded', 'Partial'].includes(row.State) ? '' : amount(row, 'Delivered') ? plural(amount(row, 'Delivered'), 'message') + ' delivered in ' + row.Days + ' days, the last on ' + on(row.LastSeen) : row.State === 'Partial' ? '' : amount(row, 'NotDelivered') ? 'Mail blocked or not delivered in the last ' + row.Days + ' days' : 'No mail sent there in the last ' + row.Days + ' days';

  // One entry per mailbox or rule. A rule that sends to several addresses is still one rule.
  const byRule = list => {
    const all = new Map();
    for (const item of list) {
      const key = [item.kind, lower(item.account), lower(item.rule)].join('|');
      all.set(key, {
        ...item,
        ...all.get(key),
        targets: [...(all.get(key)?.targets || []), item.to]
      });
    }
    return [...all.values()];
  };
  // What Exchange delivered to all addresses of one rule together.
  const delivered = rows => delivery(rows.length < 2 ? rows[0] : {
    ...rows[0],
    LastSeen: newest(rows)[0].LastSeen,
    Delivered: total(rows, 'Delivered'),
    NotDelivered: total(rows, 'NotDelivered'),
    State: rows.every(r => r?.State === 'Recorded') ? 'Recorded' : 'Partial'
  });

  // The activity report lists each address it traced. The compromise check keeps the counts of the other rules in its finding.
  const mailFact = (f, text, rows, title, finding) => rows.every(r => r.$ordinal) ? fact(text, null, f.outside.src, inventory('outside', rows, title)) : fact(text, finding);

  // Business mail that goes to a consumer mail service has its own exposure, so it is left out here.
  function forwards(f) {
    const {
      address,
      domain
    } = ReportReach;
    const all = ReportReach.forwards(f.model);
    const {
      traced
    } = all;
    // The mailbox inventory is optional. Without it, the activity report still
    // names each address that a mailbox forward sends to now.
    const boxes = f.mailboxes.rows ? all.list.filter(i => i.box && !all.isPersonal(i.to)).map(i => ({
      to: i.to,
      name: i.box.DisplayName || i.box.PrimarySmtpAddress,
      tab: 'mailboxes',
      row: i.box
    })) : [...traced].filter(([to, r]) => /Mailbox forwarding, on now/.test(r.Item) && !all.isPersonal(to)).map(([to, r]) => ({
      to,
      name: to,
      from: r.Account,
      tab: 'outside',
      row: r
    }));
    // The compromise checks read every current inbox rule. The mailbox forwards come first: they send everything.
    const rules = byRule(all.list.filter(i => i.kind === 'rule' && !all.isPersonal(i.to)));
    if (!boxes.length && !rules.length) return null;
    const listed = !!f.mailboxes.rows,
      many = listed && boxes.length > 1;
    const targets = [...new Set([...boxes.map(b => b.to), ...rules.flatMap(r => r.targets)])];
    const domains = [...new Set(targets.map(domain))].sort();
    const mail = targets.map(to => traced.get(to));
    const known = mail.filter(Boolean);
    const sent = total(known, 'Delivered');
    // Only a full trace of every address can show that nothing left.
    const quiet = !sent && mail.every(r => r?.State === 'Recorded');
    const allowed = f.check('EXO-FORWARD-001');
    const chain = [];
    if (boxes.length) chain.push(fact(listed ? plural(boxes.length, 'mailbox forwards', 'mailboxes forward') + ' all mail to an outside address.' : 'Mailbox forwarding sends mail to ' + plural(boxes.length, 'outside address', 'outside addresses') + '.', null, listed ? f.mailboxes.src : f.outside.src, inventory(listed ? 'mailboxes' : 'outside', boxes.map(b => b.row), listed ? 'Mailboxes that forward outside the organization' : 'Outside addresses that mailboxes forward to')));
    if (rules.length) chain.push(fact(plural(rules.length, 'inbox rule sends', 'inbox rules send') + ' matching mail to an outside address.', rules[0].finding));
    chain.push(fact('The mail goes to ' + plural(domains.length, 'outside domain') + ': ' + domains.join(', ') + '.'));
    if (sent || quiet) chain.push(mailFact(f, sent ? 'Exchange delivered ' + plural(sent, 'message') + ' to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + known[0].Days + ' days, including any that people sent there by hand.' : 'Exchange delivered no mail to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + known[0].Days + ' days.', known, 'Mail sent to the outside addresses that mailboxes and rules forward to', rules[0]?.finding));
    if (allowed?.status === 'Fail') chain.push(fact('Automatic forwarding to outside addresses is allowed by policy, so a new forward raises no block.', allowed));
    // The log names the mailbox its own way, so a date is shown only when one mailbox uses the address.
    const setFor = b => boxes.filter(o => o.to === b.to).length === 1 && newest(outside(f, 'ForwardChange')).find(r => address(r.OutsideParty) === b.to && /^Mailbox forwarding/.test(r.Item));
    const never = quiet ? ', but no mail was delivered there in the last ' + known[0].Days + ' days.' : '.';
    const ruled = plural(rules.length, 'inbox rule');
    const sentBy = r => r.targets.map(to => traced.get(to)).filter(Boolean);
    return {
      id: 'forwards',
      area: 'email',
      level: quiet ? 'medium' : 'high',
      count: boxes.length + rules.length,
      sentence: (!boxes.length ? ruled + (rules.length === 1 ? quiet ? ' is set to send' : ' sends' : quiet ? ' are set to send' : ' send') + ' mail outside the organization' : rules.length ? (listed ? plural(boxes.length, 'mailbox', 'mailboxes') : 'Mailbox forwarding') + ' and ' + ruled + (quiet ? ' are set to send' : ' send') + ' mail outside the organization' : (listed ? plural(boxes.length, 'mailbox', 'mailboxes') : 'Mailbox forwarding') + (quiet ? (many ? ' are' : ' is') + ' set to send' : many ? ' send' : ' sends') + ' a copy of all mail outside the organization') + never,
      chain,
      whoLabel: !rules.length ? listed ? 'Mailboxes' : 'Outside addresses' : boxes.length ? 'Mailboxes and rules' : 'Inbox rules',
      who: [...boxes.map(b => {
        const change = setFor(b);
        return entry(b.name, [listed ? 'Forwards to ' + domain(b.to) : b.from && 'From ' + b.from, delivery(traced.get(b.to)), change && 'Set on ' + on(change.FirstSeen) + ' by ' + change.Account], b.tab, b.row);
      }), ...rules.map(r => entry("Rule '" + r.rule + "'", ['In the mailbox of ' + r.account, 'Sends to ' + r.targets.join(', '), delivered(sentBy(r))], 'outside', sentBy(r)))],
      fix: 'Confirm each forward with its owner. Replace the ones still needed with a shared mailbox or connector, then block automatic forwarding to outside addresses.',
      certainty: f.tenant.rows || !listed ? 'Proven' : 'Likely',
      note: [f.tenant.rows || !listed ? '' : 'The tenant domain list is not in this run, so outside domains are inferred from mailbox addresses.', all.rulesRead ? '' : 'Current inbox rules are not in this run. The Compromise section reads them.'].filter(Boolean).join(' ')
    };
  }

  // A personal account is outside the organization's retention, access and breach controls,
  // whoever set up the forward and why.
  function personalMail(f) {
    const {
      address
    } = ReportReach;
    const all = ReportReach.forwards(f.model);
    const {
      traced
    } = all;
    const now = byRule(all.list.filter(i => all.isPersonal(i.to)));
    const sentBy = r => r.targets.map(to => traced.get(to)).filter(Boolean);
    // A change in the audit log counts when no collector saw the same forward switched on.
    const past = newest(outside(f, 'ForwardChange')).filter(r => all.isPersonal(r.OutsideParty) && !now.some(i => i.targets.includes(address(r.OutsideParty))));
    if (!now.length && !past.length) return null;
    const what = i => i.kind === 'rule' ? "Inbox rule '" + i.rule + "'" : i.kind === 'flow' ? "Mail flow rule '" + i.rule + "'" : 'Mailbox forwarding';
    const mail = [...new Set([...now.flatMap(i => i.targets), ...past.map(r => address(r.OutsideParty))])].map(to => traced.get(to)).filter(Boolean);
    const sent = total(mail, 'Delivered');
    const check = f.check('EXO-PERSONALMAIL-001');
    const rules = now.filter(i => i.kind === 'rule');
    const chain = [];
    if (now.length > rules.length) chain.push(fact(plural(now.length - rules.length, 'mailbox or mail flow rule forwards', 'mailboxes and mail flow rules forward') + ' mail to a personal mail service.', check?.status === 'Fail' ? check : null, f.mailboxes.src));
    if (rules.length) chain.push(fact(plural(rules.length, 'inbox rule does', 'inbox rules do') + ' the same for matching mail.', rules[0].finding));
    if (past.length) chain.push(fact('The audit log records ' + plural(past.length, 'other change') + ' that set up such a forward. It may have been removed since.', null, f.outside.src, inventory('outside', past, 'Forwarding set to a personal mail service')));
    if (sent) chain.push(mailFact(f, 'Exchange delivered ' + plural(sent, 'message') + ' to ' + (mail.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + mail[0].Days + ' days, including any that people sent there by hand.', mail, 'Mail sent to personal mail services', rules[0]?.finding));
    const n = now.length || past.length;
    return {
      id: 'personal-mail',
      area: 'email',
      level: now.length || sent ? 'high' : 'medium',
      count: now.length + past.length,
      sentence: now.length ? plural(n, 'forward or rule sends', 'forwards and rules send') + ' business mail to personal mail accounts.' : 'A forward to a personal mail account was set ' + (n === 1 ? 'once' : n + ' times') + ' in the last ' + past[0].Days + ' days.',
      chain,
      whoLabel: 'Forwards and rules',
      clear: '',
      who: [...now.map(i => entry(i.box?.DisplayName || i.account || i.rule, [what(i), 'Sends to ' + i.targets.join(', '), delivered(sentBy(i))], i.box ? 'mailboxes' : 'outside', i.box || sentBy(i))), ...past.map(r => entry(r.Account, [r.Item, 'To ' + r.OutsideParty, 'Set on ' + on(r.FirstSeen), delivery(traced.get(address(r.OutsideParty)))], 'outside', r))],
      fix: 'Ask each owner why the forward exists and remove it. Offer Outlook on their phone or on the web instead, then block automatic forwarding to outside addresses.',
      certainty: 'Proven',
      note: all.rulesRead ? '' : 'Current inbox rules are not in this run. The Compromise section reads them.'
    };
  }

  // Forwarding that somebody set, by inbox rule, mailbox or mail flow rule.
  // Mailbox forwards that are still on belong to the exposure above.
  function forwardChanges(f) {
    const traced = new Map(outside(f, 'Forward').map(r => [lower(r.OutsideParty), r]));
    const current = r => /^Mailbox forwarding/.test(r.Item) && /Mailbox forwarding, on now/.test(traced.get(lower(r.OutsideParty))?.Item || '');
    // An inbox rule that is still there, or a personal address, is named by its own exposure.
    const all = ReportReach.forwards(f.model);
    const ruled = new Set(all.list.filter(i => i.kind === 'rule').map(i => i.to));
    const rows = newest(outside(f, 'ForwardChange')).filter(r => !current(r) && !all.isPersonal(r.OutsideParty) && !(/^Inbox rule/.test(r.Item) && ruled.has(ReportReach.address(r.OutsideParty))));
    if (!rows.length) return null;
    const parties = [...new Set(rows.map(r => lower(r.OutsideParty)))];
    const mail = parties.map(p => traced.get(p)).filter(Boolean);
    const sent = total(mail, 'Delivered');
    const chain = [fact('The audit log records ' + plural(rows.length, 'change') + ' that sent mail to ' + plural(parties.length, 'outside address', 'outside addresses') + '.', null, f.outside.src, inventory('outside', rows, 'Forwarding set to an outside address'))];
    if (sent) chain.push(fact('Exchange delivered ' + plural(sent, 'message') + ' to ' + (parties.length === 1 ? 'this address' : 'these addresses') + ' in the last ' + mail[0].Days + ' days, including any that people sent there by hand.', null, f.outside.src, inventory('outside', mail, 'Mail sent to these outside addresses')));
    return {
      id: 'forward-changes',
      area: 'email',
      level: sent ? 'high' : 'medium',
      count: rows.length,
      sentence: 'Rules or settings that forward mail outside the organization were set ' + (rows.length === 1 ? 'once' : rows.length + ' times') + ' in the last ' + rows[0].Days + ' days.',
      chain,
      whoLabel: 'Changes',
      clear: '',
      who: rows.map(r => entry(r.OutsideParty, ['Set on ' + on(r.FirstSeen) + ' by ' + r.Account, r.Item, delivery(traced.get(lower(r.OutsideParty)))], 'outside', r)),
      fix: 'Ask each account owner whether they set the forward. If they did not, treat the account as compromised: remove the rule, reset the password and revoke its sessions.',
      certainty: 'Proven',
      note: ['The log shows that the forward was set, not whether it is still there.', partial(f, 'Outside forwarding set')].filter(Boolean).join(' ')
    };
  }
  function anonymousUse(f) {
    const rows = newest(outside(f, 'FileAccess').filter(r => r.OutsideParty === 'Anyone with the link'));
    if (!rows.length) return null;
    const opened = total(rows, 'Opened'),
      downloaded = total(rows, 'Downloaded');
    const name = path => {
      const last = ReportAssessment.text(path).split('?')[0].split('/').filter(Boolean).pop() || 'Unnamed item';
      try {
        return decodeURIComponent(last);
      } catch {
        return last;
      }
    };
    const chain = [fact('The audit log records ' + plural(opened, 'link opening') + ' and ' + plural(downloaded, 'download') + ' without a sign-in.', null, f.outside.src, inventory('outside', rows, 'Files used through links that work for anyone'))];
    const allowed = f.check('SPO-SHARING-001');
    if (allowed?.status === 'Fail') chain.push(fact('SharePoint sharing settings allow links that work for anyone.', allowed));
    return {
      id: 'anonymous-use',
      area: 'external',
      level: 'medium',
      count: rows.length,
      sentence: plural(rows.length, 'item was', 'items were') + ' opened or downloaded in the last ' + rows[0].Days + ' days through links that work for anyone.',
      chain,
      whoLabel: 'Files and folders',
      clear: '',
      who: rows.map(r => entry(name(r.Item), [amount(r, 'Opened') && 'Opened ' + plural(amount(r, 'Opened'), 'time'), amount(r, 'Downloaded') && 'Downloaded ' + plural(amount(r, 'Downloaded'), 'time'), 'Last used ' + on(r.LastSeen), r.Account && 'Link made by ' + r.Account], 'outside', r)),
      fix: 'Remove the links that are no longer needed. Share with named people instead, and set links for anyone to expire.',
      certainty: 'Proven',
      note: partial(f, 'Files opened or downloaded by outsiders')
    };
  }
  function exports(f) {
    const rows = newest(outside(f, 'Export'));
    if (!rows.length) return null;
    const people = [...new Set(rows.map(r => r.Account).filter(Boolean))];
    return {
      id: 'ediscovery-exports',
      area: 'external',
      level: 'medium',
      count: rows.length,
      sentence: plural(rows.length, 'eDiscovery export was', 'eDiscovery exports were') + ' started in the last ' + rows[0].Days + ' days.',
      chain: [fact('The audit log records ' + plural(rows.length, 'export') + ' by ' + plural(people.length, 'account') + '.', null, f.outside.src, inventory('outside', rows, 'eDiscovery exports'))],
      whoLabel: 'Exports',
      clear: '',
      who: rows.map(r => entry(r.Item || 'Unnamed export', ['Started on ' + on(r.FirstSeen) + ' by ' + r.Account], 'outside', r)),
      fix: 'Match each export to a legal or investigation request. Remove eDiscovery roles from accounts that do not need them.',
      certainty: 'Proven',
      note: ['One export can hold whole mailboxes and sites. The log does not show where the files went.', partial(f, 'eDiscovery export started')].filter(Boolean).join(' ')
    };
  }

  // Outside apps with standing access to everyone's mail, chats or files that are in use.
  function readerApps(f) {
    const found = f.check('ENTRA-ENTAPP-011');
    const saved = json(found?.evidence?.raw);
    const list = [].concat(saved?.DataReaders || []).filter(a => a && !a.IsAssessmentApp);
    const days = 30;
    const active = list.map(a => [a, ReportInventory.time(a.LastSignIn)]).filter(([, t]) => t != null && f.asOf - t <= days * ReportInventory.day).sort((a, b) => b[1] - a[1]);
    if (!active.length) return null;
    return {
      id: 'reader-apps',
      area: 'apps',
      level: 'medium',
      count: active.length,
      sentence: plural(active.length, 'outside app') + ' that can read everyone’s mail, chats or files signed in during the last ' + days + ' days.',
      chain: [fact(plural(list.length, 'app') + ' from other organizations ' + (list.length === 1 ? 'has' : 'have') + ' permission to read everyone’s mail, chats or files.', found), fact(active.length + ' of them ' + (active.length === 1 ? 'has' : 'have') + ' signed in during the last ' + days + ' days.', found)],
      whoLabel: 'Apps',
      clear: '',
      who: active.map(([a]) => entry(a.Name || a.AppId, [...ReportPermissions.list(a.Permissions).map(p => 'Can ' + (p.effect ? ReportPermissions.say(p) : 'use ' + p.name)), 'Last sign-in ' + on(a.LastSignIn)], 'outside', null)),
      fix: 'Confirm that each vendor is still in use and needs access to everything. Limit the app to the mailboxes or sites it serves, or remove it.',
      certainty: 'Likely',
      note: 'This shows access and activity, not what an app read. Permissions on the older Exchange and SharePoint interfaces are not included.'
    };
  }

  // Outside companies that can change the tenant itself. The Outside access tab joins every way in.
  function outsideAdmins(f) {
    const list = ReportOutside.build(f.model).filter(r => r.$level === 0);
    if (!list.length) return null;
    const top = r => r.paths.filter(p => p.level === 0);
    const old = r => top(r).some(p => /^Legacy delegated admin/.test(p.detail));
    const quiet = list.filter(r => r.$quiet),
      legacy = list.filter(old),
      guess = list.filter(r => r.$guess),
      eligible = list.filter(r => r.$eligible);
    const one = l => l.length === 1;
    const some = l => one(list) ? 'It ' : l.length + ' of them ';
    const show = (l, title) => ({
      tab: 'outside-access',
      ordinals: l.map(r => r.$ordinal),
      title
    });
    const src = f.users.src || f.roles.src;
    const could = list.filter(r => r.$could);
    const act = !could.length ? ' can administer the tenant' : could.length === list.length ? ' could take control of the tenant' : ' can administer the tenant or could take control of it';
    const chain = [fact(plural(list.length, 'outside party', 'outside parties') + act + ' through roles, partner groups or apps.', null, src, show(list, 'Outside parties that can administer the tenant'))];
    if (could.length) chain.push(fact(some(could) + (one(could) ? 'holds' : 'hold') + ' no admin role today, but an app of theirs has a permission that is a known way to take control.', null, src, show(could, 'Outside parties whose apps could take control')));
    if (quiet.length) chain.push(fact(some(quiet) + (one(quiet) ? 'shows' : 'show') + ' no use in the last ' + staleDays + ' days.', null, src, show(quiet, 'Outside administrators with no use in ' + staleDays + ' days')));
    if (legacy.length) chain.push(fact(some(legacy) + (one(legacy) ? 'holds' : 'hold') + ' legacy delegated admin access, which has no end date.', null, src, show(legacy, 'Outside parties with legacy delegated admin access')));
    if (eligible.length) chain.push(fact(some(eligible) + (one(eligible) ? 'has' : 'have') + ' to activate an eligible role first.', null, src, show(eligible, 'Outside parties with only eligible administrator roles')));
    if (guess.length) chain.push(fact(some(guess) + (one(guess) ? 'is' : 'are') + ' listed only because an administrator account carries the name.', null, src, show(guess, 'Outside parties matched by account name')));
    return {
      id: 'outside-admins',
      area: 'external',
      level: quiet.length || legacy.length ? 'high' : 'medium',
      count: list.length,
      sentence: plural(list.length, 'outside party', 'outside parties') + act + (quiet.length ? (one(list) ? ' and' : ', and ' + quiet.length) + (one(quiet) ? ' shows' : ' show') + ' no use in ' + staleDays + ' days.' : '.'),
      chain,
      whoLabel: 'Outside parties',
      clear: '',
      who: [...list].sort((a, b) => b.$quiet - a.$quiet || top(b).length - top(a).length).map(r => entry(r.name, [[...new Set(top(r).map(p => p.hint ? 'Account with this name' : p.type))].join(', '), old(r) && 'No end date', r.$could && r.$why.replace(/\.$/, ''), r.$eligible && 'Has to activate a role first', r.$quiet && 'No use in ' + staleDays + ' days'], 'outside-access', r)),
      fix: 'Confirm which of these companies still work for you. Mark the others Former under Inventory, Outside access to get a removal list, and give current partners only the roles they need for a fixed time.',
      certainty: guess.length === list.length ? 'Likely' : 'Proven',
      note: [guess.length && 'A name match is a hint, not proof.', !f.users.rows && 'The user inventory is not in this run, so guests are missing.'].filter(Boolean).join(' ')
    };
  }

  // Mailing lists that take mail from anyone. Spoofed mail makes the same list easier to abuse.
  function openLists(f) {
    const check = f.check('EXO-GROUPSENDER-001');
    const saved = ReportReach.json(check?.evidence?.raw);
    const broad = new Set([].concat(saved?.Broad || []).map(lower));
    const lists = [].concat(saved?.OpenLists || []).filter(l => l && broad.has(lower(l.Address)));
    if (check?.status !== 'Fail' || !lists.length) return null;
    const weak = [['DNS-SPF-001', 'SPF'], ['DNS-DMARC-001', 'DMARC']].map(([id, name]) => [f.check(id), name]).filter(([row]) => row?.status === 'Fail');
    const groups = new Map((f.groups.rows || []).map(g => [lower(g.PrimarySmtpAddress), g]));
    const size = l => ReportInventory.num(l.Members);
    const biggest = Math.max(...lists.map(l => size(l) || 0));
    return {
      id: 'open-lists',
      area: 'email',
      level: weak.length ? 'high' : 'medium',
      count: lists.length,
      sentence: 'Anyone outside the organization can write to ' + plural(lists.length, 'large or all-staff mailing list') + '.',
      chain: [fact(plural(lists.length, 'list accepts', 'lists accept') + ' mail from outside senders without approval' + (biggest ? '. The largest reaches ' + plural(biggest, 'person', 'people') + '.' : '.'), check), ...weak.map(([row, name]) => fact('The ' + name + ' check fails, so outsiders can more easily send mail that looks like yours.', row))],
      whoLabel: 'Mailing lists',
      clear: '',
      who: lists.map(l => entry(l.Name || l.Address, [size(l) != null && plural(size(l), 'member'), l.Use === 'Everyone' ? 'Named like an all-staff list' : l.Use === 'Finance' && 'Named like a finance list'], 'groups', groups.get(lower(l.Address)))),
      fix: 'Let these lists accept mail only from inside the organization. Keep a list open only when customers or vendors write to it, and hold those messages for approval.',
      certainty: 'Proven',
      note: ''
    };
  }
  const activity = (f, row) => {
    const last = ReportInventory.time(row.LastActivityDateTime) ?? ReportInventory.time(row.LastSignInDateTime);
    const age = ReportInventory.time(row.CreatedDateTime);
    const days = t => Math.floor((f.asOf - t) / ReportInventory.day);
    if (/^unavailable$/i.test(row.SignInDataStatus)) return null;
    // A new account has had no time to sign in yet.
    return last != null ? days(last) : age != null && days(age) <= 30 ? null : Infinity;
  };

  // Accounts that open or send from other people's mailboxes and deserve a second look.
  const manyMailboxes = 5;
  function mailboxAccess(f) {
    const all = ReportReach.delegates(f.model);
    if (!all?.length) return null;
    const roleOf = ReportReach.roles(f.model),
      system = ReportInventory.systemAccounts(f.model);
    const reg = new Map((f.mfa.rows || []).map(r => [lower(r.UserPrincipalName), r]));
    const found = all.map(d => {
      const user = d.kind === 'user' ? d.principal : null;
      const enabled = user && yes(user.AccountEnabled);
      // Send on behalf shows the reader who really sent the message, so it raises no question by itself.
      const strong = d.opens.size > 0 || d.sendAs;
      const idle = enabled ? activity(f, user) : null;
      return {
        d,
        user,
        many: d.opens.size >= manyMailboxes,
        deleted: d.kind === 'deleted',
        admin: strong && user && roleOf(user).admin,
        bare: strong && enabled && !system(user.UserPrincipalName) && /^false$/i.test(reg.get(lower(user.UserPrincipalName))?.IsMfaRegistered || ''),
        unused: strong && user && (!enabled ? 'Disabled account' : idle === Infinity && 'Never signed in'),
        service: strong && enabled && /^member$/i.test(user.UserType) && ReportInventory.num(user.LicenseCount) === 0
      };
    });
    const flagged = found.filter(x => x.many || x.deleted || x.admin || x.bare || x.unused || x.service);
    if (!flagged.length) return null;
    const group = key => flagged.filter(x => x[key]);
    const grants = list => inventory('mailbox-access', list.flatMap(x => x.d.rows), '');
    const people = (list, title) => inventory('users', list.map(x => x.user), title);
    const step = (key, text, title, records) => {
      const list = group(key);
      return list.length ? [fact(text(list), null, records ? f.access.src : f.users.src, {
        ...(records ? grants(list) : people(list)),
        title
      })] : [];
    };
    const n = list => list.length,
      one = list => n(list) === 1;
    const chain = [fact(plural(found.length, 'account or group has', 'accounts and groups have') + ' direct access to someone else’s mailbox.', null, f.access.src, {
      ...grants(found),
      title: 'Direct access to other people’s mailboxes'
    }), ...step('many', l => n(l) + (one(l) ? ' opens ' : ' open ') + manyMailboxes + ' or more mailboxes.', 'Access of accounts that open ' + manyMailboxes + ' or more mailboxes', true), ...step('bare', l => n(l) + (one(l) ? ' has' : ' have') + ' no MFA method registered, so a stolen password also opens those mailboxes.', 'Mailbox delegates with no MFA method registered'), ...step('admin', l => n(l) + (one(l) ? ' holds' : ' hold') + ' an administrator role.', 'Administrators who can open or send from other mailboxes'), ...step('unused', l => n(l) + (one(l) ? ' is' : ' are') + ' disabled or ' + (one(l) ? 'has' : 'have') + ' never signed in.', 'Unused accounts with access to other mailboxes'), ...step('service', l => n(l) + (one(l) ? ' has' : ' have') + ' no license, which often means a service account.', 'Unlicensed accounts with access to other mailboxes'), ...step('deleted', l => n(l) + ' no longer ' + (one(l) ? 'exists' : 'exist') + ', but the access was never removed.', 'Access left behind by deleted accounts', true)];
    const parts = [['many', l => n(l) + ' can open ' + manyMailboxes + ' or more'], ['bare', l => n(l) + (one(l) ? ' has' : ' have') + ' no MFA method'], ['admin', l => n(l) + (one(l) ? ' is an administrator' : ' are administrators')], ['unused', l => n(l) + (one(l) ? ' is' : ' are') + ' unused'], ['deleted', l => n(l) + ' no longer ' + (one(l) ? 'exists' : 'exist')]].map(([key, text]) => [group(key), text]).filter(([l]) => n(l)).map(([l, text]) => text(l));
    if (!parts.length) parts.push(n(group('service')) + (one(group('service')) ? ' has' : ' have') + ' no license');
    const rank = x => [x.bare, x.many, x.admin, x.unused, x.deleted, x.service].findIndex(Boolean);
    return {
      id: 'mailbox-access',
      area: 'email',
      level: group('bare').length ? 'high' : 'medium',
      count: flagged.length,
      sentence: 'Of ' + plural(found.length, 'account') + ' with access to other people’s mailboxes, ' + joined(parts.slice(0, 3)) + '.',
      chain,
      whoLabel: 'Delegates',
      clear: '',
      who: [...flagged].sort((a, b) => rank(a) - rank(b) || b.d.opens.size - a.d.opens.size).map(x => entry(x.deleted ? 'Deleted account' : x.d.name, [x.d.opens.size ? 'Opens ' + plural(x.d.opens.size, 'mailbox', 'mailboxes') : x.d.sends.size && 'Sends from ' + plural(x.d.sends.size, 'mailbox', 'mailboxes'), x.d.kind === 'group' && 'Group', x.bare && 'No MFA method registered', x.admin, x.unused, x.service && 'No license', x.deleted && x.d.name], x.user ? 'users' : 'mailbox-access', x.user || x.d.rows[0])),
      fix: 'Remove access that nobody needs, starting with deleted and unused accounts. Give administrators and service accounts only the mailboxes they work with, and require MFA for every delegate.',
      certainty: f.users.rows && f.mfa.rows ? 'Proven' : 'Likely',
      note: [!f.users.rows && 'The user inventory is not in this run, so accounts could not be looked up.', !f.mfa.rows && 'MFA registration is not in this run.', 'Only access to user mailboxes is read, not to shared mailboxes.'].filter(Boolean).join(' ')
    };
  }
  const {
    compliance,
    deviceUsers
  } = ReportDeviceExposures({
    lower,
    yes,
    plural,
    joined,
    staleDays,
    fact,
    inventory,
    entry,
    activity
  });
  const rules = [passwordOnly, administrators, legacyMail, personalMail, forwards, forwardChanges, mailboxAccess, openLists, outsideAdmins, anonymousUse, exports, readerApps, compliance, deviceUsers];
  function build(model) {
    if (!ReportAssessment.sources(model).length) return [];
    const f = facts(model);
    return rules.map(rule => rule(f)).filter(Boolean).sort((a, b) => levels.indexOf(a.level) - levels.indexOf(b.level) || b.count - a.count);
  }
  return {
    build,
    facts,
    policyCovered
  };
})();

// One labelled part of an expanded priority, with its label beside the content.
function BriefSection({
  title,
  note,
  children
}) {
  return /*#__PURE__*/React.createElement("section", {
    className: "brief-section"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h3", null, title), note && /*#__PURE__*/React.createElement("small", null, note)), /*#__PURE__*/React.createElement("div", null, children));
}

// One exposure inside the priority it belongs to: who is affected and the facts behind it.
function BriefExposure({
  item,
  named,
  openFinding,
  navigate
}) {
  const shown = 8;
  const [opened, setAll] = useState(false);
  const printing = usePrinting();
  const all = opened || printing;
  const {
    who,
    clear
  } = item;
  const view = ({
    tab,
    ...focus
  }) => navigate('inventory', {
    tab,
    focus
  });
  const target = step => step.findingId ? ['Open finding', () => openFinding(step.findingId, 'finding', [step.findingId])] : step.records ? ['View ' + (step.records.ordinals.length === 1 ? 'record' : step.records.ordinals.length + ' records'), () => view(step.records)] : step.sourceId ? ['View source table', () => navigate('assessment', {
    tab: 'sources',
    sourceId: step.sourceId
  })] : null;
  return /*#__PURE__*/React.createElement("div", {
    className: "brief-exposure"
  }, named && /*#__PURE__*/React.createElement("p", {
    className: "brief-exposure-name"
  }, /*#__PURE__*/React.createElement("strong", null, item.sentence), " ", /*#__PURE__*/React.createElement("b", {
    "data-severity": item.level
  }, item.level)), who.length > 0 && /*#__PURE__*/React.createElement(BriefSection, {
    title: item.whoLabel,
    note: who.length + ' in total'
  }, /*#__PURE__*/React.createElement("ul", {
    className: "brief-who"
  }, (all ? who : who.slice(0, shown)).map(({
    name,
    reasons,
    records
  }, i) => /*#__PURE__*/React.createElement("li", {
    key: i
  }, records ? /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => view(records)
  }, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, "View record for "), name) : /*#__PURE__*/React.createElement("span", null, name), reasons.length ? /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement(PermissionText, {
    text: reasons.join(' · ')
  })) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, clear)))), who.length > shown && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    "aria-expanded": all,
    onClick: () => setAll(!opened)
  }, all ? 'Show fewer' : 'Show ' + (who.length - shown) + ' more')), /*#__PURE__*/React.createElement(BriefSection, {
    title: "How we know",
    note: item.certainty === 'Proven' ? 'Proven by this run' : 'Likely, some data is missing'
  }, /*#__PURE__*/React.createElement("ul", {
    className: "brief-facts"
  }, item.chain.map((step, i) => {
    const link = target(step);
    return /*#__PURE__*/React.createElement("li", {
      key: i
    }, /*#__PURE__*/React.createElement("span", null, step.text), link && /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: link[1]
    }, link[0], /*#__PURE__*/React.createElement("span", {
      className: "sr"
    }, ": ", step.text), " ", /*#__PURE__*/React.createElement(ShellIcon, {
      name: "forward",
      size: 14
    })));
  })), item.note && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, item.note)));
}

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
    return [row.checkId + ' · ' + row.setting, ReportModel.resultLabel(row) + ' · ' + row.severity, ReportEvidence.notCollected(row)?.full && 'Not collected because: ' + ReportEvidence.notCollected(row).full, 'Observed: ' + ReportEvidence.text(observed), 'Expected: ' + ReportEvidence.text(expected), row.remediation, ...references(row).map(ref => ref.url)].filter(Boolean).join('\n');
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
    return ['**[' + md(ReportModel.resultLabel(row)) + ']** ' + md(row.setting) + ' (' + md(row.checkId) + ')', [md(row.domain || row.section), md(severity), lane].join(' · '), controls.length ? 'Frameworks: ' + controls.join(' · ') : null, label ? '\n' + label + ': ' + md(impact) : null, row.rationale ? 'Rationale: ' + md(row.rationale) : null, row.intentDesign ? 'Configured by design' + (row.intentRationale ? ': ' + md(row.intentRationale) : '') : null, '\nCurrent: ' + md(observed), 'Recommended: ' + md(expected), '\nRemediation: ' + md(row.remediation), ...references(row).map(ref => 'Reference: ' + ref.url)].filter(line => line !== null).join('\n');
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
  plan,
  navigate,
  model,
  openFinding
}) {
  const first = row.fixFirst && model.findings.find(item => ptBaseId(item.checkId) === row.fixFirst.checkId);
  const {
    grants,
    observed,
    expected,
    list
  } = ReportEvidence.details(row);
  const refs = ReportFinding.references(row);
  const note = row.decision;
  const review = ReportEvidence.caReview(row);
  const planning = plan?.[row.instanceId] || {};
  const missing = ReportEvidence.notCollected(row);
  const [riskLabel, impact] = ReportFinding.risk(row);
  const needsAction = row.actionable || row.isIndicator && ['Fail', 'Warning', 'Review'].includes(row.status);
  const context = !row.isIndicator && {
    Pass: 'This check passed. No action is required for this result.',
    Review: 'Verify the setting and any exceptions before deciding whether a change is needed.',
    Warning: 'Review the potential issue before deciding what to change.',
    NotCollected: 'The data for this check could not be read, so it neither passed nor failed. It is excluded from scores.',
    Unknown: 'Data was read, but it was not enough to determine a result.',
    Skipped: 'This check was skipped and is excluded from scores.',
    NotLicensed: 'This check requires a license that was unavailable.',
    NotApplicable: 'This check does not apply to the assessed environment.',
    Info: 'This result is for information only.'
  }[row.outcome];
  const pairs = [['Current', grants ? grants.count + ' grants across ' + grants.apps.length + ' apps' : list?.heading || (observed === '' ? 'Empty value' : observed ?? 'No observation recorded')], ['Recommended', expected], ['Owner', planning.owner || row.owner], ['Ticket', planning.ticket || row.ticket]].filter(([, v]) => ReportEvidence.present(v));
  const background = [[!needsAction && riskLabel, impact], ['Rationale', row.rationale], ['Category', row.category], ['Effort', row.effort], ['Section', row.section]].filter(([key, v]) => key && ReportEvidence.present(v));
  return /*#__PURE__*/React.createElement("div", {
    className: "ex-detail"
  }, context && !review && note?.state !== 'Active' && /*#__PURE__*/React.createElement("p", {
    className: "ex-meaning"
  }, context), missing && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, "Why it was not collected"), /*#__PURE__*/React.createElement("p", null, missing.full), missing.permission && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Access needed"), " · ", missing.permission), /*#__PURE__*/React.createElement("p", null, "Resolve the problem and run the assessment again to get a result."), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, "View collection details →")), row.intentDesign && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("strong", null, "Configured by design"), /*#__PURE__*/React.createElement("p", null, row.intentRationale)), note && /*#__PURE__*/React.createElement(DecisionNote, {
    row: row
  }), /*#__PURE__*/React.createElement(MicrosoftAnswer, {
    row: row
  }), review && /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, "Policy enabled"), /*#__PURE__*/React.createElement("p", null, observed), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => selectTab('evidence')
  }, "See exclusions by policy →")), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: review ? pairs.slice(1) : pairs
  }), (grants || list) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => selectTab('evidence')
  }, grants ? 'Compare permissions' : 'Show list', " →"), needsAction && impact && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, riskLabel === 'Risk' ? 'Why it matters' : riskLabel), /*#__PURE__*/React.createElement("p", null, ReportEvidence.text(impact))), needsAction && row.remediation && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, row.status === 'Review' ? 'What to verify' : 'Recommended steps'), /*#__PURE__*/React.createElement(FindingGuidance, {
    text: row.remediation
  }), first && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => openFinding(first.instanceId, 'finding')
  }, "Open the fix that comes first: ", first.setting, " →")), /^CA-/.test(row.checkId) && reportSections(model).pages['conditional-access'] && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('conditional-access')
  }, "Review Conditional Access coverage and overlaps →"), /^INTUNE-BASELINE-/.test(row.checkId) && !model.data.redacted && reportSections(model).pages.compliance && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('compliance', {
      scope: {
        mode: 'baselines',
        check: row.checkId.replace(/\.\d+$/, '')
      }
    })
  }, "See each setting in this baseline →"), (background.length > 0 || !needsAction && row.remediation) && /*#__PURE__*/React.createElement("details", {
    className: "ex-background"
  }, /*#__PURE__*/React.createElement("summary", null, "About this check"), /*#__PURE__*/React.createElement(EvidencePairs, {
    pairs: background
  }), !needsAction && row.remediation && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "Configuration guidance"), /*#__PURE__*/React.createElement(FindingGuidance, {
    text: row.remediation
  }))), !!refs.length && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h3", null, "References"), refs.map((ref, i) => /*#__PURE__*/React.createElement("p", {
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
  const review = ReportEvidence.caReview(row);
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
    className: review && 'ca-review',
    "data-result": row.status
  }, review?.label || ReportModel.resultLabel(row)), /*#__PURE__*/React.createElement(DecisionBadge, {
    decision: row.decision
  }), row.severity && /*#__PURE__*/React.createElement("span", {
    className: "ex-level"
  }, row.severity, " ", row.isIndicator ? 'severity' : 'control'), ReportExplore.sequence(row) !== 'none' && /*#__PURE__*/React.createElement("span", null, review && !row.otherFrameworksOnly ? 'Verify ' + ReportExplore.lanes[ReportExplore.sequence(row)].toLowerCase() : ReportExplore.lanes[ReportExplore.sequence(row)], !review && row.actionable && row.effort && ' · ' + row.effort + ' effort')), /*#__PURE__*/React.createElement("div", {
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
  })), tab === 'history' && (History ? /*#__PURE__*/React.createElement(History, props) : /*#__PURE__*/React.createElement("p", null, model.data.assessedAt, " · ", ReportModel.resultLabel(row), ". No linked baseline for this observation."))), position >= 0 && ids.length > 1 && /*#__PURE__*/React.createElement("footer", {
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

// The in-report how-to. It names only the pages this run produced, and lists the
// rest with what would add them, so a reader never looks for a missing tab.
const guidePages = {
  briefing: ['See what to fix first, the pass rates and what was collected.'],
  explore: ['Search and filter every check, then open one for its evidence, fix and framework mappings.', 'check results'],
  actions: ['Plan remediation by Now, Next and Later, and record decisions.', 'check results'],
  'conditional-access': ['Compare policy coverage, trace exclusions and simulate a policy change.', 'Conditional Access policy data'],
  sharepoint: ['Investigate broad access and prepare site owner tasks.', 'SharePoint review data'],
  inventory: ['Browse users, groups, devices, mailboxes and apps, and review accounts.', 'the Inventory section'],
  'outside-access': ['See who outside your organization has a way in, and whether it is still used.'],
  'value-opportunity': ['See which features in your licenses are in use, which seats to review and when subscriptions end.', 'the Value Opportunity section, included in -Comprehensive'],
  'secure-score': ['See what Microsoft measures on your devices and in on-premises Active Directory, and where its answer differs from a finding.', 'Secure Score items from Defender for Endpoint or Defender for Identity'],
  compliance: ['Review gaps against CIS, NIST, SOC 2 and other standards, and compare Intune policies with device baselines.', 'framework mappings'],
  changes: ['See new accounts, roles and access, and which results changed since an earlier baseline.', 'an earlier baseline'],
  assessment: ['Check collection gaps, permissions, source tables and run details.']
};
const guideSteps = [{
  title: 'Check the scope',
  link: 'See what was collected',
  view: 'assessment',
  state: {
    tab: 'collection'
  },
  text: /*#__PURE__*/React.createElement(React.Fragment, null, "See which sections ran, which have gaps and which were left out. A missing result is not a pass. The clipboard icon beside ", /*#__PURE__*/React.createElement("b", null, "Export"), " opens these details from any page.")
}, {
  title: 'Pick a priority',
  link: 'Open the Briefing',
  view: 'briefing',
  needs: 'explore',
  text: /*#__PURE__*/React.createElement(React.Fragment, null, "Read ", /*#__PURE__*/React.createElement("b", null, "Top priority"), ", then expand a group under ", /*#__PURE__*/React.createElement("b", null, "Where to start"), " to see its checks.")
}, {
  title: 'Verify the evidence',
  link: 'Browse findings',
  view: 'explore',
  text: /*#__PURE__*/React.createElement(React.Fragment, null, "Open a finding to compare the current and recommended settings. Its ", /*#__PURE__*/React.createElement("b", null, "Evidence"), " tab shows what was observed.")
}, {
  title: 'Plan the fix',
  link: 'Open the action plan',
  view: 'actions',
  needs: 'explore',
  text: /*#__PURE__*/React.createElement(React.Fragment, null, "On ", /*#__PURE__*/React.createElement("b", null, "Findings"), ", open the ", /*#__PURE__*/React.createElement("b", null, "Actions"), " tab to assign owners, record tickets and adjust the timing.")
}, {
  title: 'Save your work',
  text: /*#__PURE__*/React.createElement(React.Fragment, null, "Choose ", /*#__PURE__*/React.createElement("b", null, "Export"), ", then ", /*#__PURE__*/React.createElement("b", null, "Save working copy"), ". Your plan and decisions are lost when you close the report unless you save a copy. To share the results, send the ", /*#__PURE__*/React.createElement("b", null, "Client summary"), " with the full report. It has the top priorities and next steps.")
}];

// Where a page sits when it is not an entry of its own in the menu.
function guidePlace(sections, id) {
  if (id === 'assessment') return 'Icon beside Export';
  if (id === 'actions' && sections.pages.explore) return 'Tab on ' + pageLabels.explore;
  const group = reportMenu(sections).find(entry => entry.items?.some(item => item.view === id));
  return group && group.label + ' menu';
}

// What would add a missing page. A run from before the page existed has the section's files,
// but not the results the page shows, so running the section is not the missing step.
function guideNeeds(model, id) {
  const older = id === 'value-opportunity' && model.sources.some(src => src?.section === 'ValueOpportunity');
  return older ? 'a new assessment, because this run has no results for it' : guidePages[id][1];
}
function ReportGuide({
  model,
  navigate,
  sections
}) {
  const {
    pages
  } = sections;
  const listed = Object.entries(pageLabels).filter(([id]) => guidePages[id]);
  const missing = listed.filter(([id]) => !pages[id]);
  // Outside access is a tab on Inventory, but the menu lists it by name.
  const present = listed.filter(([id]) => pages[id]).flatMap(([view, label]) => [{
    view,
    label
  }, ...tenantItems(sections).filter(item => item.view === view && item.tab)]);
  const steps = guideSteps.filter(step => [step.needs, step.view].every(id => !id || pages[id]));
  return /*#__PURE__*/React.createElement("section", {
    className: "guide",
    "aria-label": "Report guide"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h1", null, "How to use this report"), /*#__PURE__*/React.createElement("p", null, "This report shows how your Microsoft 365 settings compare with recommended security settings. It works offline, and nothing you do here changes your tenant.")), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "guide-start"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "guide-start"
  }, "Where to start"), /*#__PURE__*/React.createElement("ol", {
    className: "guide-steps"
  }, steps.map(({
    title,
    text,
    link,
    view,
    state
  }) => /*#__PURE__*/React.createElement("li", {
    className: "card",
    key: title
  }, /*#__PURE__*/React.createElement("h3", null, title), /*#__PURE__*/React.createElement("p", null, text), link && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate(view, state)
  }, link, " ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  })))))), /*#__PURE__*/React.createElement("div", {
    className: "guide-reference"
  }, /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "guide-pages"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "guide-pages"
  }, "What each page is for"), /*#__PURE__*/React.createElement("dl", null, present.map(({
    view,
    tab,
    label
  }) => /*#__PURE__*/React.createElement("div", {
    key: label
  }, /*#__PURE__*/React.createElement("dt", null, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate(view, tab && {
      tab
    })
  }, label), guidePlace(sections, view) && /*#__PURE__*/React.createElement("small", null, guidePlace(sections, view))), /*#__PURE__*/React.createElement("dd", null, guidePages[tab || view][0])))), missing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "guide-missing"
  }, /*#__PURE__*/React.createElement("strong", null, "Not in this report:"), ' ', missing.map(([id, label]) => label + ' (needs ' + guideNeeds(model, id) + ')').join(', '), ".")), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "guide-results"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "guide-results"
  }, "How to read the results"), /*#__PURE__*/React.createElement(ResultKey, null))), /*#__PURE__*/React.createElement("p", null, "To find a check, control or page from anywhere, press ", /*#__PURE__*/React.createElement("kbd", null, "Ctrl K"), " or ", /*#__PURE__*/React.createElement("kbd", null, "/"), "."));
}
reportViews.guide = ReportGuide;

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
  }, /*#__PURE__*/React.createElement("span", null, /*#__PURE__*/React.createElement("strong", null, row.setting || row.checkId), /*#__PURE__*/React.createElement("small", null, [row.checkId, row.domain, row.instanceId].filter(Boolean).join(' · '))), /*#__PURE__*/React.createElement("span", null, ReportModel.resultLabel(row)), /*#__PURE__*/React.createElement(ShellIcon, {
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
  }) : /*#__PURE__*/React.createElement("p", null, "This link does not match a result in this report."), props.sections.pages.explore && /*#__PURE__*/React.createElement("button", {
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
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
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
  }, key[0].toUpperCase() + key.slice(1)))), tab === 'finding' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("strong", null, ReportModel.resultLabel(row)), /*#__PURE__*/React.createElement("p", null, row.remediation)), tab === 'evidence' && /*#__PURE__*/React.createElement(React.Fragment, null, row.sourceRef && /*#__PURE__*/React.createElement("p", null, row.sourceRef.fileName, " · record ", row.sourceRef.ordinal), /*#__PURE__*/React.createElement("h3", null, "Observed value"), /*#__PURE__*/React.createElement("p", null, String(row.current ?? 'Unavailable')), /*#__PURE__*/React.createElement("h3", null, "Expected value"), /*#__PURE__*/React.createElement("p", null, String(row.recommended ?? 'Unavailable'))), tab === 'mappings' && (Mapping ? /*#__PURE__*/React.createElement(Mapping, props) : /*#__PURE__*/React.createElement("p", null, row.frameworks?.join(', ') || 'No mappings recorded.')), tab === 'history' && (History ? /*#__PURE__*/React.createElement(History, props) : /*#__PURE__*/React.createElement("p", null, "No individual history recorded.")), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => copyLink(tab)
  }, "Copy link"));
}

// Inventory reads the run's source CSVs. A Full report embeds them; a
// Lightweight report needs the original file, verified against its hash.
// Filters and sorting live in component state, never in the address.
const ReportInventory = (() => {
  const day = 86400000;
  const collator = new Intl.Collator('en', {
    numeric: true,
    sensitivity: 'base'
  });
  const time = value => {
    const t = Date.parse(value);
    return Number.isFinite(t) ? t : null;
  };
  const date = value => {
    const t = time(value);
    return t == null ? ReportAssessment.text(value) : new Date(t).toISOString().slice(0, 10);
  };
  const yes = value => /^true$/i.test(ReportAssessment.text(value));
  const num = value => {
    const n = Number(value);
    return value === '' || value == null || !Number.isFinite(n) ? null : n;
  };
  function asOf(model) {
    return time(model.data.assessedAt) ?? Date.now();
  }
  function source(model, fileName) {
    return ReportAssessment.sources(model).find(s => s.fileName.toLowerCase() === fileName.toLowerCase() && s.state !== 'Blocked') || null;
  }
  // Records keep their source ordinal so each row links back to the original CSV.
  function records(model, src) {
    if (!src) return {};
    const {
      rows,
      local,
      error
    } = ReportAssessment.tableFor(model, src);
    if (!rows) return {
      local,
      error
    };
    return {
      local,
      rows: rows.map((cells, i) => {
        const row = Object.create(null);
        src.headers.forEach((h, j) => {
          if (!(h in row)) row[h] = cells[j] ?? '';
        });
        row.$ordinal = i + 1;
        return row;
      })
    };
  }
  // Why an account belongs to no person: directory sync, an Exchange system mailbox or a
  // Bookings calendar. Entra can't identify a Bookings account, so that needs the mailbox list.
  function systemAccounts(model) {
    const lower = v => ReportAssessment.text(v).trim().toLowerCase();
    const read = file => records(model, source(model, file)).rows || [];
    const known = new Map();
    for (const r of read('28-Mailbox-Inventory.csv')) if (/^schedulingmailbox$/i.test(r.RecipientTypeDetails)) for (const name of [r.UserPrincipalName, r.PrimarySmtpAddress]) if (name) known.set(lower(name), 'Bookings scheduling mailbox');
    for (const r of read('03-MFA-Report.csv')) if (/^excluded$/i.test(r.MfaScope)) known.set(lower(r.UserPrincipalName), r.MfaScopeReason || 'Cannot do MFA');
    return upn => known.get(lower(upn)) || (/^healthmailbox/i.test(upn || '') ? 'Exchange health mailbox' : '');
  }
  // The number of records, or null when the file has other rows and is not loaded.
  function count(model, src, keep) {
    if (!src?.readable) return null;
    return keep ? records(model, src).rows?.filter(keep).length ?? null : src.rowCount;
  }
  function compare(type) {
    if (type === 'date') return (a, b) => (time(a) ?? -Infinity) - (time(b) ?? -Infinity);
    if (type === 'number') return (a, b) => (num(a) ?? -Infinity) - (num(b) ?? -Infinity);
    return (a, b) => collator.compare(ReportAssessment.text(a), ReportAssessment.text(b));
  }
  const value = (column, row) => column.value ? column.value(row) : row[column.key];
  const shown = (column, row) => {
    const v = value(column, row);
    if (Array.isArray(v)) return v.join(', ');
    return column.type === 'date' ? date(v) : ReportAssessment.text(v);
  };
  return {
    day,
    time,
    date,
    yes,
    num,
    asOf,
    source,
    records,
    systemAccounts,
    count,
    compare,
    value,
    shown,
    collator
  };
})();
const inventoryDays = (model, days) => row => {
  const t = ReportInventory.time(row);
  return t != null && ReportInventory.asOf(model) - t > days * ReportInventory.day;
};

// The outside activity file holds one Coverage row per activity, which says how
// much of the period was read. Those rows label the tiles and never count as activity.
const outsideActivity = [['Forward', 'Mail sent to a forwarding address'], ['ForwardChange', 'Outside forwarding set'], ['FileAccess', 'Files opened or downloaded by outsiders'], ['Sharing', 'Files and sites shared outside'], ['Export', 'eDiscovery export started']];
const outsideRead = (rows, activity) => rows.find(r => r.RecordType === 'Coverage' && r.Activity === activity);
// Each activity counts something else, so one column says what the number means.
const outsideAmount = r => {
  const parts = [['Delivered', 'delivered'], ['NotDelivered', 'not delivered'], ['Opened', 'opened'], ['Downloaded', 'downloaded']].filter(([key]) => ReportInventory.num(r[key]) > 0).map(([key, label]) => Number(r[key]).toLocaleString() + ' ' + label);
  if (parts.length) return parts.join(', ');
  if (r.RecordType === 'Forward') return r.State === 'Recorded' ? 'No mail' : r.State;
  const n = ReportInventory.num(r.Events);
  return r.RecordType === 'Sharing' && n ? n.toLocaleString() + ' shared' : '';
};
const outsideItem = r => {
  try {
    return decodeURI(r.Item);
  } catch {
    return r.Item;
  }
};

// Each dataset names its source file, the section that collects it and its
// quick filters. Columns missing from a source are dropped at render. A dataset
// with rows that are not records names the ones to keep.
const inventoryDatasets = [{
  id: 'users',
  label: 'Users',
  file: '27-User-Inventory.csv',
  section: 'Inventory'
},
// Outside access joins many files, so it is offered when any of them can name an outside party.
{
  id: 'outside-access',
  label: 'Outside access',
  files: ['27-User-Inventory.csv', '06b-Enterprise-Apps.csv', '11d-Outside-Activity.csv'],
  section: 'Identity',
  joined: true
}, {
  id: 'groups',
  label: 'Groups',
  file: '29-Group-Inventory.csv',
  section: 'Inventory',
  columns: [['DisplayName', 'Group'], ['GroupType', 'Type'], ['PrimarySmtpAddress', 'Address'], ['MemberCount', 'Members', 'number'], ['ExternalMemberCount', 'External members', 'number'], ['ManagedBy', 'Managed by'], ['WhenCreated', 'Created', 'date']],
  facets: ['GroupType'],
  signals: () => [['empty', 'No members', r => ReportInventory.num(r.MemberCount) === 0], ['unmanaged', 'No manager', r => !r.ManagedBy], ['external', 'External members', r => ReportInventory.num(r.ExternalMemberCount) > 0]]
}, {
  id: 'teams',
  label: 'Teams',
  file: '30-Teams-Inventory.csv',
  section: 'Inventory',
  columns: [['DisplayName', 'Team'], ['Visibility', 'Visibility'], ['OwnerCount', 'Owners', 'number'], ['Owners', 'Owner accounts'], ['MemberCount', 'Members', 'number'], ['ChannelCount', 'Channels', 'number'], ['SharedChannels', 'Shared channels', 'number'], ['IsArchived', 'Archived'], ['CreatedDateTime', 'Created', 'date']],
  facets: ['Visibility', 'IsArchived'],
  signals: () => [['ownerless', 'No owner', r => ReportInventory.num(r.OwnerCount) === 0], ['single', 'One owner', r => ReportInventory.num(r.OwnerCount) === 1], ['public', 'Public', r => /^public$/i.test(r.Visibility)], ['shared', 'Shared channels', r => ReportInventory.num(r.SharedChannels) > 0]]
}, {
  id: 'devices',
  label: 'Devices',
  file: '13-Device-Summary.csv',
  section: 'Intune',
  columns: [['DeviceName', 'Device'], ['UserDisplayName', 'User'], ['OperatingSystem', 'OS'], ['OsVersion', 'Version'], ['ComplianceState', 'Compliance'], ['ManagementAgent', 'Management'], ['LastSyncDateTime', 'Last sync', 'date'], ['EnrolledDateTime', 'Enrolled', 'date', 'hidden'], ['Manufacturer', 'Manufacturer', 'text', 'hidden'], ['Model', 'Model'], ['SerialNumber', 'Serial', 'text', 'hidden']],
  facets: ['OperatingSystem', 'ComplianceState', 'ManagementAgent'],
  signals: model => [['noncompliant', 'Not compliant', r => r.ComplianceState && !/^compliant$/i.test(r.ComplianceState)], ['stale', 'No sync in 30 days', r => inventoryDays(model, 30)(r.LastSyncDateTime)], ['unassigned', 'No user', r => !r.UserPrincipalName && !r.UserDisplayName]]
}, {
  id: 'mailboxes',
  label: 'Mailboxes',
  file: '28-Mailbox-Inventory.csv',
  section: 'Inventory',
  columns: [['DisplayName', 'Mailbox'], ['PrimarySmtpAddress', 'Address'], ['RecipientTypeDetails', 'Type'], ['TotalItemSizeMB', 'Size (MB)', 'number'], ['ItemCount', 'Items', 'number', 'hidden'], ['ArchiveStatus', 'Archive'], ['ForwardingSmtpAddress', 'Forwards to'], ['LitigationHoldEnabled', 'Litigation hold'], ['HiddenFromAddressLists', 'Hidden', 'text', 'hidden'], ['WhenCreated', 'Created', 'date']],
  facets: ['RecipientTypeDetails', 'ArchiveStatus', 'LitigationHoldEnabled'],
  signals: () => [['forwarding', 'Forwarding', r => !!(r.ForwardingSmtpAddress || r.ForwardingAddress)], ['shared', 'Shared mailbox', r => /shared/i.test(r.RecipientTypeDetails)], ['hidden', 'Hidden from address lists', r => ReportInventory.yes(r.HiddenFromAddressLists)]]
}, {
  id: 'mailbox-access',
  label: 'Mailbox access',
  file: '11c-Mailbox-Permissions.csv',
  section: 'Inventory',
  columns: [['Mailbox', 'Mailbox'], ['MailboxAddress', 'Address'], {
    key: 'PermissionType',
    label: 'Access',
    value: r => ({
      FullAccess: 'Open the mailbox',
      SendAs: 'Send as',
      SendOnBehalf: 'Send on behalf'
    })[r.PermissionType] || r.PermissionType
  }, {
    key: 'GrantedTo',
    label: 'Given to',
    value: r => /^S-1-5-21-/i.test(r.GrantedTo) ? 'Deleted account (' + r.GrantedTo + ')' : r.GrantedTo
  }],
  facets: ['PermissionType'],
  signals: () => [['open', 'Open the mailbox', r => /^fullaccess$/i.test(r.PermissionType)], ['sendas', 'Send as the owner', r => /^sendas$/i.test(r.PermissionType)], ['deleted', 'Given to a deleted account', r => /^S-1-5-21-/i.test(r.GrantedTo), 'medium']]
}, {
  id: 'sites',
  label: 'SharePoint sites',
  file: '31-SharePoint-Inventory.csv',
  section: 'Inventory',
  columns: [['SiteName', 'Site'], ['SiteUrl', 'URL'], ['SiteType', 'Type'], ['SitePrivacy', 'Privacy'], ['OwnerDisplayName', 'Owner'], ['StorageUsedMB', 'Storage (MB)', 'number'], ['FileCount', 'Files', 'number'], ['LastActivityDate', 'Last activity', 'date'], ['SiteSensitivity', 'Sensitivity']],
  facets: ['SiteType', 'SitePrivacy'],
  signals: model => [['inactive', 'No activity in 90 days', r => inventoryDays(model, 90)(r.LastActivityDate)], ['ownerless', 'No owner recorded', r => !r.OwnerDisplayName && !r.OwnerPrincipalName]]
}, {
  id: 'onedrive',
  label: 'OneDrive',
  file: '32-OneDrive-Inventory.csv',
  section: 'Inventory',
  columns: [['OwnerDisplayName', 'Owner'], ['OwnerPrincipalName', 'Account'], ['StorageUsedMB', 'Storage (MB)', 'number'], ['FileCount', 'Files', 'number'], ['LastActivityDate', 'Last activity', 'date'], ['LockState', 'Lock state'], ['IsDeleted', 'Deleted']],
  facets: ['LockState', 'IsDeleted'],
  signals: model => [['inactive', 'No activity in 90 days', r => inventoryDays(model, 90)(r.LastActivityDate)], ['locked', 'Locked', r => /^locked$/i.test(r.LockState)]]
}, {
  id: 'apps',
  label: 'App registrations',
  file: '06-App-Registrations.csv',
  section: 'Identity',
  columns: [['DisplayName', 'Application'], ['AppId', 'Application ID'], ['SignInAudience', 'Audience'], ['PasswordCredentialCount', 'Secrets', 'number'], ['KeyCredentialCount', 'Certificates', 'number'], ['EarliestExpiry', 'Earliest expiry', 'date'], ['ExpiredCredentials', 'Expired', 'number'], ['CreatedDateTime', 'Created', 'date']],
  facets: ['SignInAudience'],
  signals: () => [['expired', 'Expired credentials', r => ReportInventory.num(r.ExpiredCredentials) > 0], ['secrets', 'Uses client secrets', r => ReportInventory.num(r.PasswordCredentialCount) > 0], ['multitenant', 'Multitenant', r => r.SignInAudience && !/^AzureADMyOrg$/i.test(r.SignInAudience)]]
}, {
  id: 'enterprise-apps',
  label: 'Enterprise apps',
  file: '06b-Enterprise-Apps.csv',
  section: 'Identity',
  columns: [['DisplayName', 'Application'], ['Origin', 'Published by'], ['PublisherName', 'Publisher'], ['VerifiedPublisher', 'Verified publisher'], {
    key: 'PermissionTier',
    label: 'Highest access',
    value: r => ReportPermissions.app(r).label,
    sortValue: r => ReportPermissions.app(r).label,
    render: r => /*#__PURE__*/React.createElement(AppHighest, {
      row: r
    })
  }, {
    key: '$permissions',
    label: 'App permissions',
    type: 'number',
    value: r => String((r.ApplicationPermissions || '').split(';').filter(p => p.trim()).length)
  }, {
    key: 'ApplicationPermissions',
    label: 'Permission names',
    hidden: true,
    render: r => /*#__PURE__*/React.createElement(PermissionText, {
      text: r.ApplicationPermissions
    })
  }, ['DirectoryRoles', 'Directory roles'], ['DelegatedPermissions', 'Delegated permissions', 'text', 'hidden'], ['UserConsents', 'User consents', 'number', 'hidden'], ['CreatedDateTime', 'Added', 'date'], ['FirstGrantDateTime', 'First permission', 'date'], {
    key: 'LastSignInDateTime',
    label: 'Last sign-in',
    type: 'date',
    sortValue: r => r.LastSignInDateTime,
    value: r => r.LastSignInDateTime ? ReportInventory.date(r.LastSignInDateTime) : /^available$/i.test(r.SignInDataStatus) ? 'None recorded' : 'Not collected'
  }, ['Enabled', 'Enabled'], ['AppId', 'Application ID', 'text', 'hidden'], ['PublisherTenantId', 'Publisher tenant ID', 'text', 'hidden']],
  facets: ['Origin', 'PermissionTier', 'Enabled'],
  detail: r => /*#__PURE__*/React.createElement(AppAccess, {
    row: r,
    heading: "What this app can do"
  }),
  told: ['PermissionTier', 'ApplicationPermissions', 'DelegatedPermissions', 'DirectoryRoles'],
  signals: model => {
    const outside = r => /^outside publisher$/i.test(r.Origin) && !ReportInventory.yes(r.IsAssessmentApp);
    const strong = r => ReportPermissions.app(r).high;
    return [['outside', 'From outside publishers', outside], ['strong', 'Outside, with high access', r => outside(r) && strong(r), 'high'], ['unverified', 'Outside, not verified', r => outside(r) && !r.VerifiedPublisher], ['unused', 'High access, no sign-in in 90 days', r => !/^microsoft$/i.test(r.Origin) && strong(r) && /^available$/i.test(r.SignInDataStatus) && (!r.LastSignInDateTime || inventoryDays(model, 90)(r.LastSignInDateTime))]];
  }
}, {
  id: 'roles',
  label: 'Admin roles',
  file: '04-Admin-Roles.csv',
  section: 'Identity',
  columns: [['RoleName', 'Role'], ['MemberDisplayName', 'Member'], ['MemberUPN', 'Account'], ['MemberType', 'Member type'], ['AssignmentType', 'Assignment'], ['Scope', 'Scope'], ['OnPremisesSyncEnabled', 'Synced'], ['HomeTenantId', 'Partner tenant ID']],
  facets: ['RoleName', 'MemberType', 'AssignmentType'],
  signals: () => [['synced', 'Synced from on-premises', r => ReportInventory.yes(r.OnPremisesSyncEnabled)], ['nonuser', 'Group or service principal', r => r.MemberType && !/^user$/i.test(r.MemberType)], ['partner', 'Partner in another tenant', r => /^partnergroup$/i.test(r.MemberType)]]
}, {
  id: 'licenses',
  label: 'Licenses',
  file: '08-License-Summary.csv',
  section: 'Licensing',
  columns: [['License', 'SKU'], ['Assigned', 'Assigned', 'number'], ['Total', 'Total', 'number'], {
    key: '$free',
    label: 'Unassigned',
    type: 'number',
    value: r => {
      const a = ReportInventory.num(r.Assigned),
        t = ReportInventory.num(r.Total);
      return a == null || t == null ? '' : String(t - a);
    }
  }],
  signals: () => [['unused', 'Unassigned seats', r => ReportInventory.num(r.Total) > ReportInventory.num(r.Assigned)]]
}, {
  id: 'outside',
  label: 'Outside activity',
  file: '11d-Outside-Activity.csv',
  section: 'Email',
  keep: r => r.RecordType !== 'Coverage',
  columns: [{
    key: 'OutsideParty',
    label: 'Outside party',
    value: r => r.OutsideParty || 'Not recorded'
  }, ['Activity', 'Activity'], ['Account', 'Account'], {
    key: '$item',
    label: 'What',
    value: outsideItem
  }, {
    key: '$amount',
    label: 'Amount',
    type: 'number',
    value: outsideAmount,
    sortValue: r => r.Events
  }, ['LastSeen', 'Last seen', 'date'], ['FirstSeen', 'First seen', 'date', 'hidden'], ['Files', 'Files', 'number', 'hidden'], ['Detail', 'Detail', 'text', 'hidden']],
  facets: ['Activity'],
  signals: (model, all) => outsideActivity.map(([type, activity]) => {
    const read = outsideRead(all, activity);
    const days = read ? 'Last ' + read.Days + ' days' : '';
    return [type, activity, r => r.RecordType === type, undefined, false, !read || read.State === 'Not collected' ? {
      missing: 'Not collected'
    } : {
      note: days + (read.State !== 'Complete' ? ', partly read' : type === 'Forward' ? ', without older inbox rules' : '')
    }];
  }),
  notice: OutsideRules,
  about: OutsideCoverage
}];
const inventoryPageSizes = [25, 50, 100, 250];
const inventoryColumn = c => Array.isArray(c) ? {
  key: c[0],
  label: c[1],
  type: c[2] || 'text',
  hidden: c[3] === 'hidden'
} : {
  type: 'text',
  ...c
};

// Inbox rules older than the audit log are known only to the compromise check, so its result is linked.
function OutsideRules({
  model,
  navigate
}) {
  const found = model.indicators.find(row => /^IOC-INBOXRULE-001\b/i.test(row.checkId) && row.status === 'Fail');
  return found ? /*#__PURE__*/React.createElement("p", null, "The compromise checks found inbox rules that send mail outside. Some may be too old for this list.", ' ', /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('briefing', {
      brief: 'hunt'
    })
  }, "See each rule and the mail delivered")) : null;
}
// Zero means nothing only where the period was read in full, so each activity says what was read.
function OutsideCoverage({
  rows
}) {
  const read = outsideActivity.map(([, activity]) => outsideRead(rows, activity)).filter(Boolean);
  return /*#__PURE__*/React.createElement("details", {
    className: "inv-coverage",
    open: read.some(r => r.State !== 'Complete')
  }, /*#__PURE__*/React.createElement("summary", null, "What was read"), /*#__PURE__*/React.createElement("dl", {
    className: "assess-fields"
  }, read.map(r => /*#__PURE__*/React.createElement("div", {
    key: r.Activity
  }, /*#__PURE__*/React.createElement("dt", null, r.Activity), /*#__PURE__*/React.createElement("dd", null, r.State === 'Complete' ? 'Read in full, last ' + r.Days + ' days.' : r.State === 'Partial' ? 'Partly read, last ' + r.Days + ' days.' : r.State + '.', " ", r.Detail)))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Files copied after a normal download, and what an app read, are not in these records."));
}

// A count that filters the table. A null count means its source was not loaded, which is not the same as zero.
function InventoryTile({
  label,
  count,
  level,
  note,
  missing: reason = 'Not loaded',
  active,
  onClick
}) {
  const missing = count == null;
  return /*#__PURE__*/React.createElement("button", {
    className: "inv-tile",
    "data-level": count ? level : undefined,
    "aria-pressed": active,
    disabled: !count && !active,
    onClick: onClick
  }, /*#__PURE__*/React.createElement("strong", null, missing ? '—' : count.toLocaleString()), /*#__PURE__*/React.createElement("span", null, label), (missing || note) && /*#__PURE__*/React.createElement("small", null, missing ? reason : note));
}

// One table for every dataset. Quick filters combine with OR, facets with AND.
function InventoryTable({
  id,
  title,
  preferences,
  setPreferences,
  rows,
  columns,
  facets = [],
  signals = [],
  navigate,
  src,
  detail,
  told = [],
  toolbar,
  exportExtra,
  initial,
  picked: shared,
  onPick
}) {
  const [query, setQuery] = useState('');
  // A parent can own the quick filters so its summary tiles and the table stay in step.
  const [own, setOwn] = useState(() => initial?.signals || []);
  const picked = shared ?? own;
  const setPicked = onPick ?? setOwn;
  const [filters, setFilters] = useState({});
  const [sort, setSort] = useState(null);
  const [page, setPage] = useState(0);
  const [size, setSize] = useState(inventoryPageSizes[0]);
  const [open, setOpen] = useState(initial?.open ?? null);
  const [hidden, setHidden] = useState(() => columns.filter(c => c.hidden).map(c => c.key));
  const visibleColumns = columns.filter((c, i) => i === 0 || !hidden.includes(c.key));
  const [dragWidths, setDragWidths] = useState(null);
  const widths = dragWidths || preferences.inventoryWidths[id] || {};
  const setWidths = next => setPreferences(p => ({
    inventoryWidths: {
      ...p.inventoryWidths,
      [id]: next
    }
  }));
  // The browser sizes the columns until the first resize fixes them.
  const sized = visibleColumns.some(c => widths[c.key]);
  const width = c => widths[c.key] || ExploreColumn.width(c.key);
  // Signals marked as summary-only filter the table but are offered by the parent, not repeated here.
  const counts = useMemo(() => signals.filter(sig => !sig[4]).map(([id, label, test, level,, extra]) => ({
    id,
    label,
    count: extra?.missing ? null : rows.filter(test).length,
    level,
    ...extra
  })), [rows, signals]);
  const choices = useMemo(() => Object.fromEntries(facets.map(f => {
    const values = new Map();
    for (const row of rows) {
      const v = ReportInventory.shown(f, row) || '(blank)';
      values.set(v, (values.get(v) || 0) + 1);
    }
    return [f.key, [...values].sort(([a], [b]) => ReportInventory.collator.compare(a, b))];
  })), [rows, facets]);
  const results = useMemo(() => {
    const search = query.trim().toLowerCase();
    const tests = signals.filter(([id]) => picked.includes(id)).map(s => s[2]);
    const out = rows.filter(row => (!tests.length || tests.some(t => t(row))) && facets.every(f => !filters[f.key] || (ReportInventory.shown(f, row) || '(blank)') === filters[f.key]) && (!search || columns.some(c => ReportInventory.shown(c, row).toLowerCase().includes(search))));
    if (sort) {
      const column = columns.find(c => c.key === sort.key);
      const cmp = ReportInventory.compare(column?.type);
      const key = column?.sortValue || (row => ReportInventory.value(column, row));
      if (column) out.sort((a, b) => cmp(key(a), key(b)) * (sort.desc ? -1 : 1));
    }
    return out;
  }, [rows, query, picked, filters, sort, columns, facets, signals]);
  const pages = size ? Math.ceil(results.length / size) : 1;
  const at = Math.min(page, Math.max(0, pages - 1));
  const shown = usePrintPage(at, size);
  const visible = shown.size ? results.slice(shown.page * shown.size, (shown.page + 1) * shown.size) : results;
  const reset = fn => (...args) => {
    setPage(0);
    fn(...args);
  };
  const toggle = reset(id => setPicked(p => p.includes(id) ? p.filter(x => x !== id) : [...p, id]));
  function exportRows() {
    const extra = exportExtra || {
      headers: [],
      cells: () => []
    };
    ReportAssessment.download(ReportAssessment.csv([...columns.map(c => c.label), ...extra.headers], results.map(row => [...columns.map(c => ReportInventory.shown(c, row)), ...extra.cells(row)])), 'Inventory-' + title.replace(/[^A-Za-z0-9]+/g, '-') + '.csv');
  }
  const filtered = query || picked.length || Object.values(filters).some(Boolean);
  return /*#__PURE__*/React.createElement(React.Fragment, null, !!counts.length && /*#__PURE__*/React.createElement("div", {
    className: "inv-tiles inv-quick",
    role: "group",
    "aria-label": title + ' quick filters'
  }, counts.map(({
    id,
    ...tile
  }) => /*#__PURE__*/React.createElement(InventoryTile, {
    key: id,
    ...tile,
    active: picked.includes(id),
    onClick: () => toggle(id)
  }))), /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tools inv-tools"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: query,
    placeholder: 'Search ' + title.toLowerCase(),
    "aria-label": 'Search ' + title,
    onChange: e => reset(setQuery)(e.target.value)
  }), facets.map(f => /*#__PURE__*/React.createElement("label", {
    key: f.key
  }, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, f.label), /*#__PURE__*/React.createElement("select", {
    "aria-label": f.label,
    value: filters[f.key] || '',
    onChange: e => reset(setFilters)({
      ...filters,
      [f.key]: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, f.label, " · All"), choices[f.key].map(([v, n]) => /*#__PURE__*/React.createElement("option", {
    key: v,
    value: v
  }, v, " (", n, ")"))))), toolbar, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !results.length,
    onClick: exportRows
  }, "Export ", filtered ? 'matching' : 'all', " rows"), filtered && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      setQuery('');
      setPicked([]);
      setFilters({});
      setPage(0);
    }
  }, "Clear filters")), /*#__PURE__*/React.createElement("div", {
    className: "flex inv-meta"
  }, /*#__PURE__*/React.createElement("p", {
    className: "muted",
    "aria-live": "polite"
  }, results.length.toLocaleString(), " of ", rows.length.toLocaleString(), " records"), columns.length > 4 && /*#__PURE__*/React.createElement("details", {
    className: "inv-columns"
  }, /*#__PURE__*/React.createElement("summary", null, "Columns · ", visibleColumns.length, " of ", columns.length), /*#__PURE__*/React.createElement("div", {
    className: "assess-options"
  }, columns.slice(1).map(c => /*#__PURE__*/React.createElement("label", {
    key: c.key
  }, /*#__PURE__*/React.createElement("input", {
    type: "checkbox",
    checked: !hidden.includes(c.key),
    onChange: () => setHidden(h => h.includes(c.key) ? h.filter(k => k !== c.key) : [...h, c.key])
  }), c.label))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Exports include every column. ", sized && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => setWidths({})
  }, "Reset column widths")))), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table inv-table",
    tabIndex: 0,
    role: "region",
    "aria-label": title
  }, /*#__PURE__*/React.createElement("table", {
    "data-sized": sized || undefined,
    style: sized ? {
      width: visibleColumns.reduce((n, c) => n + width(c), 0)
    } : undefined
  }, sized && /*#__PURE__*/React.createElement("colgroup", null, visibleColumns.map(c => /*#__PURE__*/React.createElement("col", {
    key: c.key,
    style: {
      width: width(c)
    }
  }))), /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, visibleColumns.map(c => /*#__PURE__*/React.createElement("th", {
    key: c.key,
    scope: "col",
    "aria-sort": sort?.key === c.key ? sort.desc ? 'descending' : 'ascending' : 'none'
  }, c.sortable === false ? c.label : /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => setSort(sort?.key === c.key && !sort.desc ? {
      key: c.key,
      desc: true
    } : sort?.key === c.key ? null : {
      key: c.key,
      desc: false
    })
  }, c.label, " ", /*#__PURE__*/React.createElement("span", {
    "aria-hidden": "true"
  }, sort?.key === c.key ? sort.desc ? '↓' : '↑' : '↕')), /*#__PURE__*/React.createElement(ExploreResizer, {
    auto: true,
    field: c.key,
    fields: visibleColumns.map(v => v.key),
    label: c.label,
    widths: widths,
    setWidths: setDragWidths,
    commit: setWidths
  }))))), /*#__PURE__*/React.createElement("tbody", null, visible.map(row => {
    const expanded = open === row.$ordinal;
    return /*#__PURE__*/React.createElement(React.Fragment, {
      key: row.$ordinal
    }, /*#__PURE__*/React.createElement("tr", {
      "aria-current": expanded || undefined
    }, visibleColumns.map((c, i) => /*#__PURE__*/React.createElement("td", {
      key: c.key,
      "data-type": c.type
    }, i === 0 ? /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      "aria-expanded": expanded,
      onClick: () => setOpen(expanded ? null : row.$ordinal)
    }, ReportInventory.shown(c, row) || '(no name)') : c.render ? c.render(row) : ReportInventory.shown(c, row) || /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, "—")))), expanded && /*#__PURE__*/React.createElement("tr", {
      className: "inv-detail"
    }, /*#__PURE__*/React.createElement("td", {
      colSpan: visibleColumns.length
    }, /*#__PURE__*/React.createElement("div", {
      className: "inv-record"
    }, detail?.(row), src && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement(AssessmentFields, {
      values: Object.fromEntries(Object.entries(row).filter(([k]) => !k.startsWith('$') && !told.includes(k))),
      labels: Object.fromEntries(src.headers.map(h => [h, h]))
    }), /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => navigate('assessment', {
        tab: 'sources',
        sourceId: src.sourceId,
        ordinal: row.$ordinal
      })
    }, "View source record ", row.$ordinal, " · ", src.fileName, " →"))))));
  })))), /*#__PURE__*/React.createElement(PrintLimit, {
    total: results.length
  }), /*#__PURE__*/React.createElement(AssessmentPager, {
    page: at,
    size: size,
    length: results.length,
    onPage: setPage,
    sizes: inventoryPageSizes,
    onSize: n => {
      setPage(0);
      setSize(n);
    }
  }));
}
function InventorySource({
  model,
  set,
  src,
  local,
  error,
  refresh
}) {
  const [message, setMessage] = useState('');
  async function attach(e) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    try {
      ReportAssessment.attached(model).set(src.sourceId, await ReportAssessment.verify(src, file));
      setMessage('Verified against this run’s SHA-256 hash.');
      refresh();
    } catch (err) {
      setMessage(err.message);
    }
  }
  if (!src) return /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, set.label, " not collected"), /*#__PURE__*/React.createElement("p", null, "This run has no ", set.file, " source. Include ", /*#__PURE__*/React.createElement("code", null, "-Section ", set.section), " in the next assessment", set.section === 'Inventory' ? ' (opt-in, not part of the default sections)' : '', " and generate a Full report to browse it here."));
  if (['Missing', 'Unreadable'].includes(src.state)) return /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, set.label, " unavailable"), /*#__PURE__*/React.createElement("p", null, "The run lists ", src.fileName, ", but the file was ", src.state.toLowerCase(), " when this report was generated. Check the collection status."));
  if (src.state === 'Empty') return /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, "No ", set.label.toLowerCase(), " recorded"), /*#__PURE__*/React.createElement("p", null, src.fileName, " has no records."));
  return /*#__PURE__*/React.createElement("div", {
    className: "card"
  }, /*#__PURE__*/React.createElement("h2", null, set.label, " · original records are not embedded in this copy"), error && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, error), src.state === 'Excluded' ? /*#__PURE__*/React.createElement("p", null, src.exclusionReason || 'This source was excluded from the report.') : src.canAttach ? /*#__PURE__*/React.createElement("label", null, "Choose the original ", src.fileName, " to verify it locally. Nothing is uploaded.", /*#__PURE__*/React.createElement("input", {
    type: "file",
    accept: ".csv",
    onChange: attach
  })) : /*#__PURE__*/React.createElement("p", null, "A Full report or a source with a recorded hash is required. Current state: ", src.state, "."), message && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), local && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Verified local file. Reloading discards it."));
}

// A link can name the exact records it is about. Only those are listed, under the
// statement that led here, and a single record opens straight away.
function InventoryFocus({
  focus,
  rows,
  set,
  navigate,
  children
}) {
  const wanted = useMemo(() => {
    const ids = new Set(focus.ordinals);
    return rows.filter(row => ids.has(row.$ordinal));
  }, [rows, focus]);
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card inv-focus"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, focus.from || 'From the Briefing'), /*#__PURE__*/React.createElement("h2", null, focus.title), /*#__PURE__*/React.createElement("p", null, "Showing ", wanted.length.toLocaleString(), " of ", rows.length.toLocaleString(), " records in ", set.label, ".")), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => navigate('inventory', {
      tab: set.id
    })
  }, "Show all ", set.label.toLowerCase())), children({
    rows: wanted,
    initial: {
      open: wanted.length === 1 ? wanted[0].$ordinal : null
    }
  }));
}
// Bring the columns that explain the link next to the name and tuck the rest away.
function inventoryFocusColumns(columns, focus, keys) {
  if (!focus) return columns;
  const at = c => keys.includes(c.key) ? keys.indexOf(c.key) : keys.length;
  return [columns[0], ...columns.slice(1).map(c => ({
    ...c,
    hidden: !keys.includes(c.key)
  })).sort((a, b) => at(a) - at(b))];
}
function InventoryDataset({
  model,
  route,
  navigate,
  set,
  preferences,
  setPreferences
}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const src = ReportInventory.source(model, set.file);
  const {
    rows: all,
    local,
    error
  } = useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const rows = useMemo(() => set.keep ? all?.filter(set.keep) : all, [all, set]);
  const columns = useMemo(() => rows ? set.columns.map(inventoryColumn).filter(c => c.value || src.headers.includes(c.key)) : [], [rows, set]);
  const facets = useMemo(() => columns.filter(c => set.facets?.includes(c.key)), [columns, set]);
  const signals = useMemo(() => set.signals && all ? set.signals(model, all) : [], [set, model.data, all]);
  if (!rows) return /*#__PURE__*/React.createElement(InventorySource, {
    model,
    set,
    src,
    local,
    error,
    refresh
  });
  return /*#__PURE__*/React.createElement(React.Fragment, null, local && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Verified local file. Reloading discards its contents. ", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      ReportAssessment.attached(model).delete(src.sourceId);
      refresh();
    }
  }, "Detach file")), !route.focus && set.notice && /*#__PURE__*/React.createElement(set.notice, {
    model,
    navigate
  }), route.focus ? /*#__PURE__*/React.createElement(InventoryFocus, {
    focus: route.focus,
    rows,
    set,
    navigate
  }, focused => /*#__PURE__*/React.createElement(InventoryTable, {
    id: set.id,
    title: set.label,
    preferences,
    setPreferences,
    columns,
    facets,
    navigate,
    src,
    detail: set.detail,
    told: set.told,
    ...focused
  })) : /*#__PURE__*/React.createElement(InventoryTable, {
    key: set.id,
    id: set.id,
    title: set.label,
    preferences,
    setPreferences,
    rows,
    columns,
    facets,
    signals,
    navigate,
    src,
    detail: set.detail,
    told: set.told
  }), !route.focus && set.about && /*#__PURE__*/React.createElement(set.about, {
    rows: all
  }));
}
function InventoryPage(props) {
  const {
    model,
    route,
    navigate
  } = props;
  const {
    inventory: available
  } = reportSections(model);
  const {
    set
  } = available.find(item => item.set.id === route.tab) || available[0];
  const tab = set.id;
  // A focused list starts fresh, so no filter from an earlier visit can hide it.
  const key = tab + (route.focus ? ':' + route.focus.ordinals.join() : '');
  return /*#__PURE__*/React.createElement("section", {
    className: "assess inv",
    "aria-label": "Inventory"
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-head"
  }, /*#__PURE__*/React.createElement("h1", null, "Inventory"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Browse the accounts, groups, devices and resources this assessment collected. Every row links to its source record. Counts reflect the tenant at collection time.")), /*#__PURE__*/React.createElement("div", {
    className: "flex assess-tabs",
    role: "group",
    "aria-label": "Inventory type"
  }, available.map(({
    set,
    src
  }) => /*#__PURE__*/React.createElement("button", {
    key: set.id,
    className: "shell-link",
    "aria-pressed": set.id === tab,
    onClick: () => navigate('inventory', {
      tab: set.id
    })
  }, set.label, /*#__PURE__*/React.createElement("span", {
    className: "inv-count"
  }, (set.joined ? ReportOutside.build(model).length : ReportInventory.count(model, src, set.keep))?.toLocaleString() ?? '—')))), set.id === 'users' ? /*#__PURE__*/React.createElement(InventoryAccounts, {
    key: key,
    ...props,
    set: set
  }) : set.joined ? /*#__PURE__*/React.createElement(OutsideAccess, {
    key: key,
    ...props,
    set: set
  }) : /*#__PURE__*/React.createElement(InventoryDataset, {
    key: key,
    ...props,
    set: set
  }));
}
reportViews.inventory = InventoryPage;

// Account review joins the user inventory with the MFA, admin role and device
// sources. Signals are prompts for a person to check, never a verdict.
// Decisions are private working-copy state: finalized copies drop them.
const accountDecisions = ['Keep', 'Disable', 'Remove', 'Investigate'];
const accountDayChoices = [30, 60, 90, 180, 365];
// Inactivity bands, longest first. Severity rises with time since the last sign-in.
const accountTiers = [{
  days: 365,
  label: '365+ days',
  level: 'critical'
}, {
  days: 180,
  label: '180–364 days',
  level: 'high'
}, {
  days: 90,
  label: '90–179 days',
  level: 'medium'
}, {
  days: 60,
  label: '60–89 days',
  level: 'low'
}, {
  days: 30,
  label: '30–59 days',
  level: 'info'
}];
const ReportAccounts = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  // Guest UPNs look like name_home.example#EXT#@tenant; the home domain follows the last underscore.
  function guestOrg(row) {
    if (!/^guest$/i.test(row.UserType)) return '';
    const local = lower(row.UserPrincipalName).split('#ext#')[0];
    const at = local.lastIndexOf('_');
    return local.includes('#') || at < 0 ? '' : local.slice(at + 1);
  }
  function tier(row) {
    if (!row.$enabled || !row.$known) return null;
    if (row.$last == null) return row.$age == null || row.$age > 30 ? {
      days: Infinity,
      label: 'Never signed in',
      level: 'high',
      never: true
    } : null;
    return accountTiers.find(t => row.$idle >= t.days) || null;
  }
  const keyOf = row => row.ObjectId ? 'id:' + lower(row.ObjectId) : 'upn:' + lower(row.UserPrincipalName);
  function reviews(overrides) {
    const out = {};
    for (const [key, item] of Object.entries(overrides?.accountReviews || {})) {
      if (typeof key !== 'string' || !item || typeof item !== 'object') continue;
      const decision = accountDecisions.includes(item.decision) ? item.decision : '';
      const note = typeof item.note === 'string' ? item.note.slice(0, 1000) : '';
      if (decision || note) out[key] = {
        decision,
        note,
        reviewedOn: typeof item.reviewedOn === 'string' ? item.reviewedOn.slice(0, 10) : ''
      };
    }
    return out;
  }
  function index(rows, keys, pick) {
    const map = new Map();
    for (const row of rows || []) for (const key of keys(row).filter(Boolean)) {
      if (!map.has(key)) map.set(key, []);
      map.get(key).push(pick(row));
    }
    return map;
  }
  // The few facts that make one account matter more than another. Ordinary access, such as
  // owning a team or a device, stays in the detail so the tags keep their meaning.
  function tags(row) {
    const {
      access,
      forwards,
      synced,
      passwordOnly
    } = row.$reach;
    const active = row.$roles.filter(role => !/\(eligible\)$/.test(role));
    const personal = forwards.some(f => f.personal);
    return [active.length && [active.includes('Global Administrator') ? 'Global Admin' : 'Admin role', 'critical'], row.$enabled && passwordOnly && ['Password only', 'high'], access?.opens.size && ['Opens ' + access.opens.size + (access.opens.size === 1 ? ' mailbox' : ' mailboxes'), 'medium'], !access?.opens.size && access?.sendAs && ['Sends as others', 'medium'], forwards.length && [personal ? 'Forwards to personal mail' : 'Forwards outside', 'medium'], active.length && synced && ['Admin controlled by AD', 'high']].filter(Boolean);
  }
  // Build once per source set; the inactivity window is applied by the signals.
  function build(model) {
    const reach = ReportReach.build(model);
    const read = file => ReportInventory.records(model, ReportInventory.source(model, file)).rows;
    const mfa = index(read('03-MFA-Report.csv'), r => [lower(r.UserPrincipalName)], r => r);
    const roles = index(read('04-Admin-Roles.csv'), r => ['id:' + lower(r.MemberId), 'upn:' + lower(r.MemberUPN)], r => r.RoleName && r.RoleName + (/^eligible$/i.test(r.AssignmentType || '') ? ' (eligible)' : ''));
    const devices = index(read('13-Device-Summary.csv'), r => [lower(r.UserPrincipalName)], r => r);
    const mfaKnown = mfa.size > 0;
    const system = ReportInventory.systemAccounts(model);
    const asOf = ReportInventory.asOf(model);
    return rows => rows.map(row => {
      const upn = lower(row.UserPrincipalName);
      const m = mfa.get(upn)?.[0];
      const assigned = [...new Set([...(roles.get('id:' + lower(row.ObjectId)) || []), ...(roles.get('upn:' + upn) || [])])].filter(Boolean).sort();
      const last = ReportInventory.time(row.LastActivityDateTime);
      const created = ReportInventory.time(row.CreatedDateTime);
      const known = !/^unavailable$/i.test(row.SignInDataStatus);
      return Object.assign(row, {
        $key: keyOf(row),
        $enabled: ReportInventory.yes(row.AccountEnabled),
        $known: known,
        $last: last,
        $idle: last == null ? null : Math.max(0, Math.floor((asOf - last) / ReportInventory.day)),
        $age: created == null ? null : Math.max(0, Math.floor((asOf - created) / ReportInventory.day)),
        $mfa: !mfaKnown ? 'Not loaded' : !m ? 'No record' : /^true$/i.test(m.IsMfaRegistered) ? 'Registered' : /^false$/i.test(m.IsMfaRegistered) ? 'Not registered' : 'Unknown',
        $mfaRow: m || null,
        $system: ReportInventory.yes(row.AccountEnabled) ? system(row.UserPrincipalName) : '',
        $roles: assigned,
        $devices: devices.get(upn) || [],
        $guestOrg: guestOrg(row),
        $reach: reach(row)
      });
    }).map(row => {
      row.$tier = tier(row);
      row.$tags = tags(row);
      return row;
    });
  }
  // [id, label, test, explanation, needs review, level]
  function signals(days) {
    const member = r => /^member$/i.test(r.UserType);
    const older = (r, n) => r.$age == null || r.$age > n;
    return [...accountTiers.map(t => ['idle' + t.days, 'No sign-in ' + t.label, r => r.$tier === t, 'Enabled account whose latest interactive or non-interactive sign-in was ' + t.label.replace('+', ' or more') + ' before collection.', t.days >= days, t.level]), ['never', 'Never signed in', r => !!r.$tier?.never, 'Enabled account created more than 30 days before collection with no recorded sign-in.', true, 'high'], ['adminNoMfa', 'Admin without MFA', r => r.$roles.length > 0 && r.$mfa === 'Not registered', 'Account with a directory role and no registered MFA method.', true, 'critical'], ['disabledAdmin', 'Disabled with admin roles', r => !r.$enabled && r.$roles.length > 0, 'Disabled account that still holds a directory role. Remove the role even though sign-in is blocked.', true, 'high'], ['disabledLicensed', 'Disabled with licenses', r => !r.$enabled && ReportInventory.num(r.LicenseCount) > 0, 'Disabled account that still consumes licenses.', true, 'medium'], ['disabledDevices', 'Disabled with managed devices', r => !r.$enabled && r.$devices.length > 0, 'Disabled account that still owns Intune-managed devices. Retire or reassign them.', true, 'medium'], ['pending', 'Invitation not accepted', r => /^pendingacceptance$/i.test(r.ExternalUserState) && older(r, 30), 'Guest invited more than 30 days before collection who has not redeemed the invitation.', true, 'low'], ['disabledClean', 'Disabled, fully cleaned up', r => !r.$enabled && !r.$roles.length && !r.$devices.length && !(ReportInventory.num(r.LicenseCount) > 0), 'Disabled account with no licenses, admin roles or managed devices.', false, 'info'], ['admins', 'Admin roles', r => r.$roles.length > 0, 'Account with at least one directory role.', false], ['noMfa', 'Member without MFA', r => r.$enabled && member(r) && !r.$system && r.$mfa === 'Not registered', 'Enabled member account with no registered MFA method.', false], ['system', 'System account', r => !!r.$system, 'Enabled account that belongs to no person: directory sync, an Exchange system mailbox or a Bookings calendar. It cannot register MFA, so check that nobody can sign in with it.', false], ['unlicensed', 'Unlicensed member', r => r.$enabled && member(r) && ReportInventory.num(r.LicenseCount) === 0, 'Often a service, shared or resource account. Confirm it has an owner.', false], ['guests', 'Guests', r => /^guest$/i.test(r.UserType), 'External guest account.', false]];
  }
  return {
    keyOf,
    reviews,
    build,
    signals,
    guestOrg
  };
})();
function AccountDecision({
  row,
  reviews,
  save
}) {
  const item = reviews[row.$key] || {};
  return /*#__PURE__*/React.createElement("select", {
    className: "inv-decision",
    "aria-label": 'Decision for ' + (row.DisplayName || row.UserPrincipalName),
    value: item.decision || '',
    "data-decision": item.decision || undefined,
    onChange: e => save(row, {
      decision: e.target.value,
      note: item.note || ''
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "Not reviewed"), accountDecisions.map(d => /*#__PURE__*/React.createElement("option", {
    key: d
  }, d)));
}

// Everything the account reaches, each with a link to exactly those records.
function AccountReach({
  row,
  navigate
}) {
  const {
    access,
    forwards,
    groups,
    teams,
    synced,
    passwordOnly,
    missing
  } = row.$reach;
  const name = row.DisplayName || row.UserPrincipalName;
  const list = items => items.length > 6 ? items.slice(0, 6).join(', ') + ' and ' + (items.length - 6) + ' more' : items.join(', ');
  const link = (tab, rows, title) => rows.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('inventory', {
      tab,
      focus: {
        ordinals: rows.map(r => r.$ordinal),
        title: title + ' ' + name,
        from: 'From ' + name
      }
    })
  }, "View ", rows.length === 1 ? 'record' : rows.length + ' records', /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, ": ", title, " ", name));
  const boxes = map => list([...map.values()].map(r => r.Mailbox || r.MailboxAddress));
  const lines = [['Admin roles', row.$roles.length > 0 && list(row.$roles)], ['Opens mailboxes', access?.opens.size > 0 && boxes(access.opens), access && link('mailbox-access', access.rows, 'Mailbox access of')], ['Sends from mailboxes', access?.sends.size > 0 && boxes(access.sends), !access?.opens.size && access && link('mailbox-access', access.rows, 'Mailbox access of')], ['Forwards mail', forwards.length > 0 && list([...new Set(forwards.map(f => (f.kind === 'rule' ? "Rule '" + f.rule + "' to " : 'To ') + f.to + (f.personal ? ' (personal mail)' : '')))])], ['Manages groups', groups.length > 0 && list(groups.map(g => g.DisplayName)), link('groups', groups, 'Groups managed by')], ['Owns teams', teams.length > 0 && list(teams.map(t => t.DisplayName)), link('teams', teams, 'Teams owned by')], ['Uses devices', row.$devices.length > 0 && list(row.$devices.map(d => d.DeviceName || 'Unnamed device')), link('devices', row.$devices, 'Devices assigned to')], ['Controlled by', synced ? 'On-premises Active Directory. Whoever controls that directory controls this account.' : 'Microsoft Entra ID only'], ['Sign-in strength', row.$enabled && (row.$guestOrg ? 'Set by the organization the guest belongs to' : passwordOnly ? 'A password is enough: no policy asks this account for MFA' : row.$mfa === 'Registered' ? 'MFA registered' + (row.$mfaRow?.MfaStrength ? ', strongest method: ' + row.$mfaRow.MfaStrength.toLowerCase() : '') : row.$mfa === 'Not registered' && 'No MFA method registered')]].filter(([, text]) => text);
  return /*#__PURE__*/React.createElement("section", {
    className: "inv-reach",
    "aria-label": 'What ' + name + ' reaches'
  }, /*#__PURE__*/React.createElement("h3", null, "What this account reaches"), /*#__PURE__*/React.createElement("dl", null, lines.map(([label, text, action]) => /*#__PURE__*/React.createElement("div", {
    key: label
  }, /*#__PURE__*/React.createElement("dt", null, label), /*#__PURE__*/React.createElement("dd", null, text, " ", action)))), missing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Not in this run: ", missing.join(', '), ". The brackets name the section that collects ", missing.length === 1 ? 'it' : 'each one', "."));
}
function AccountDetail({
  row,
  reviews,
  save,
  flags,
  navigate
}) {
  const item = reviews[row.$key] || {};
  const [note, setNote] = useState(item.note || '');
  const m = row.$mfaRow;
  const hits = flags.filter(([,, test]) => test(row));
  return /*#__PURE__*/React.createElement("div", {
    className: "inv-account"
  }, !!hits.length && /*#__PURE__*/React.createElement("ul", {
    className: "inv-reasons"
  }, hits.map(([id, label,, why]) => /*#__PURE__*/React.createElement("li", {
    key: id
  }, /*#__PURE__*/React.createElement("strong", null, label, "."), " ", why))), /*#__PURE__*/React.createElement(AccountReach, {
    row,
    navigate
  }), /*#__PURE__*/React.createElement(AssessmentFields, {
    values: {
      'System account': row.$system || undefined,
      'MFA': row.$mfa + (m?.MfaStrength ? ' · ' + m.MfaStrength : ''),
      'Registered methods': m?.MethodsRegistered,
      'Default method': m?.DefaultMfaMethod,
      'Days since sign-in': row.$idle ?? (row.$known ? 'Never' : 'Unavailable')
    }
  }), /*#__PURE__*/React.createElement("form", {
    className: "inv-note",
    onSubmit: e => {
      e.preventDefault();
      save(row, {
        decision: item.decision || '',
        note
      });
    }
  }, /*#__PURE__*/React.createElement("label", null, "Review note", /*#__PURE__*/React.createElement("textarea", {
    value: note,
    maxLength: 1000,
    rows: 2,
    onChange: e => setNote(e.target.value),
    placeholder: "Owner, ticket or reason"
  })), /*#__PURE__*/React.createElement("button", {
    className: "btn"
  }, "Save note")));
}
function InventoryAccounts({
  model,
  route,
  navigate,
  set,
  overrides,
  updateWork,
  notify,
  preferences,
  setPreferences
}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const [days, setDays] = useState(90);
  const [picked, setPicked] = useState(null);
  const src = ReportInventory.source(model, set.file);
  const loaded = useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const rows = useMemo(() => loaded.rows && ReportAccounts.build(model)(loaded.rows), [loaded, model.data]);
  const reviews = useMemo(() => ReportAccounts.reviews(overrides), [overrides]);
  const flags = useMemo(() => ReportAccounts.signals(days), [days]);
  const needs = useMemo(() => flags.filter(f => f[4]), [flags]);
  const signals = useMemo(() => [['review', 'Needs review', r => needs.some(([,, t]) => t(r))], ['active', 'Signed in within 30 days', r => r.$enabled && r.$known && r.$idle != null && r.$idle < 30], ...flags].map(([id, label, test]) => [id, label, test, undefined, true]), [flags, needs]);
  function save(row, {
    decision,
    note
  }) {
    const next = {
      ...reviews
    };
    if (decision || note.trim()) next[row.$key] = {
      decision,
      note: note.trim(),
      reviewedOn: new Date().toISOString().slice(0, 10)
    };else delete next[row.$key];
    updateWork({
      overrides: {
        ...overrides,
        accountReviews: next
      }
    });
    notify('Account review updated. Save a working copy to keep it.');
  }
  const {
    focus
  } = route;
  const columns = useMemo(() => inventoryFocusColumns([{
    key: 'DisplayName',
    label: 'Account'
  }, {
    key: 'UserPrincipalName',
    label: 'Sign-in name'
  }, {
    key: '$signals',
    label: 'Review signals',
    value: r => needs.filter(([,, t]) => t(r)).map(f => f[1]),
    render: r => needs.filter(([,, t]) => t(r)).map(([id, label]) => /*#__PURE__*/React.createElement("span", {
      key: id,
      className: "inv-flag"
    }, label))
  }, {
    key: '$reach',
    label: 'Reach',
    type: 'number',
    value: r => r.$tags.map(t => t[0]),
    sortValue: r => r.$tags.length,
    render: r => r.$tags.length ? r.$tags.map(([label, level]) => /*#__PURE__*/React.createElement("span", {
      key: label,
      className: "inv-tier inv-tag",
      "data-level": level
    }, label)) : /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, "—")
  }, {
    key: '$decision',
    label: 'Decision',
    value: r => reviews[r.$key]?.decision || 'Not reviewed',
    render: r => /*#__PURE__*/React.createElement(AccountDecision, {
      row: r,
      reviews,
      save
    })
  }, {
    key: 'UserType',
    label: 'Type'
  }, {
    key: '$tier',
    label: 'Inactivity',
    value: r => r.$tier ? r.$tier.never ? 'Never signed in' : 'No sign-in ' + r.$tier.label : !r.$enabled ? 'Disabled' : !r.$known ? 'Unknown' : r.$idle == null ? 'New account' : 'Active',
    sortValue: r => r.$tier ? r.$tier.days : r.$enabled && r.$known ? r.$idle ?? 0 : -1,
    type: 'number',
    render: r => r.$tier ? /*#__PURE__*/React.createElement("span", {
      className: "inv-tier",
      "data-level": r.$tier.level
    }, r.$tier.never ? 'Never signed in' : r.$tier.label) : /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, !r.$enabled ? 'Disabled' : !r.$known ? 'Unknown' : r.$idle == null ? 'New account' : 'Active')
  }, {
    key: '$state',
    label: 'State',
    value: r => r.$enabled ? 'Enabled' : 'Disabled'
  }, {
    key: '$last',
    label: 'Last sign-in',
    type: 'date',
    value: r => r.$last != null ? r.LastActivityDateTime : r.$known ? 'Never' : 'Unavailable'
  }, {
    key: 'LastSignInDateTime',
    label: 'Last interactive sign-in',
    type: 'date',
    hidden: true,
    render: r => {
      const at = ReportInventory.time(r.LastSignInDateTime);
      if (at == null) return r.$known ? 'None recorded' : 'Unavailable';
      const ago = Math.max(0, Math.floor((ReportInventory.asOf(model) - at) / ReportInventory.day));
      return ReportInventory.date(r.LastSignInDateTime) + ' (' + ago + (ago === 1 ? ' day' : ' days') + ' earlier)';
    }
  }, {
    key: '$idle',
    label: 'Days idle',
    type: 'number',
    value: r => r.$idle == null ? '' : String(r.$idle)
  }, {
    key: '$mfa',
    label: 'MFA',
    value: r => r.$mfa
  }, {
    key: '$roles',
    label: 'Admin roles',
    value: r => r.$roles
  }, {
    key: 'LicenseCount',
    label: 'Licenses',
    type: 'number'
  }, {
    key: '$devices',
    label: 'Devices',
    type: 'number',
    value: r => String(r.$devices.length),
    hidden: true
  }, {
    key: 'Source',
    label: 'Source',
    hidden: true
  }, {
    key: 'Department',
    label: 'Department',
    hidden: true
  }, {
    key: 'JobTitle',
    label: 'Job title',
    hidden: true
  }, {
    key: 'CreatedDateTime',
    label: 'Created',
    type: 'date',
    hidden: true
  }, {
    key: 'ExternalUserState',
    label: 'Invitation',
    hidden: true
  }, {
    key: '$guestOrg',
    label: 'Guest organization',
    value: r => r.$guestOrg,
    hidden: true
  }].filter(c => c.key.startsWith('$') || src?.headers.includes(c.key)), focus, ['UserPrincipalName', 'LastSignInDateTime', '$last', '$roles', '$reach', '$mfa', '$state', '$decision']), [src, needs, reviews, overrides, focus]);
  const facets = useMemo(() => columns.filter(c => ['UserType', '$state', 'Source', '$mfa', '$decision', '$guestOrg'].includes(c.key)), [columns]);
  if (!rows) return /*#__PURE__*/React.createElement(InventorySource, {
    model,
    set,
    src,
    local: loaded.local,
    error: loaded.error,
    refresh
  });
  const table = {
    id: 'users',
    title: 'Users',
    preferences,
    setPreferences,
    columns,
    facets,
    signals,
    navigate,
    src,
    exportExtra: {
      headers: ['Review note', 'Reviewed on', 'Object ID'],
      cells: r => [reviews[r.$key]?.note || '', reviews[r.$key]?.reviewedOn || '', r.ObjectId || '']
    },
    detail: row => /*#__PURE__*/React.createElement(AccountDetail, {
      key: row.$key,
      row,
      reviews,
      save,
      flags,
      navigate
    })
  };
  // The Briefing asked for specific accounts, so show those and not the whole review.
  if (focus) return /*#__PURE__*/React.createElement(InventoryFocus, {
    focus,
    rows,
    set,
    navigate
  }, focused => /*#__PURE__*/React.createElement(InventoryTable, {
    ...table,
    rows: focused.rows,
    initial: focused.initial
  }));
  const flagged = rows.filter(r => needs.some(([,, t]) => t(r)));
  const decided = Object.fromEntries(accountDecisions.map(d => [d, 0]));
  let reviewed = 0;
  for (const r of rows) {
    const d = reviews[r.$key]?.decision;
    if (d) decided[d]++;
  }
  for (const r of flagged) if (reviews[r.$key]?.decision) reviewed++;
  const noSignIns = rows.some(r => !r.$known);
  const active = picked ?? (flagged.length ? ['review'] : []);
  const pick = id => setPicked(p => {
    const now = p ?? active;
    return now.includes(id) ? now.filter(x => x !== id) : [id];
  });
  const tally = id => {
    const test = signals.find(s => s[0] === id)?.[2];
    return test ? rows.filter(test).length : 0;
  };
  const enabled = rows.filter(r => r.$enabled && r.$known).length;
  const disabled = rows.filter(r => !r.$enabled).length;
  const orgs = new Map();
  for (const r of rows) if (r.$guestOrg) {
    const o = orgs.get(r.$guestOrg) || {
      n: 0,
      stale: 0
    };
    o.n++;
    if (r.$tier && (r.$tier.never || r.$tier.days >= 90)) o.stale++;
    orgs.set(r.$guestOrg, o);
  }
  const guestOrgs = [...orgs].sort((a, b) => b[1].n - a[1].n || a[0].localeCompare(b[0]));
  const companions = [['03-MFA-Report.csv', 'MFA'], ['04-Admin-Roles.csv', 'admin role'], ['13-Device-Summary.csv', 'device']].map(([file, label]) => ({
    file,
    label,
    src: ReportInventory.source(model, file)
  })).filter(c => !c.src?.readable || !ReportAssessment.tableFor(model, c.src).rows);
  const missing = file => companions.some(c => c.file === file);
  // needs lists the companion sources a count depends on.
  const tile = (id, label, level, {
    note,
    needs: files = []
  } = {}) => /*#__PURE__*/React.createElement(InventoryTile, {
    key: id,
    label,
    level,
    note,
    count: files.some(missing) ? null : tally(id),
    active: active.includes(id),
    onClick: () => pick(id)
  });
  const band = (title, scope, tiles) => /*#__PURE__*/React.createElement("div", {
    className: "inv-band",
    role: "group",
    "aria-label": title + ', ' + scope
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-band-head"
  }, /*#__PURE__*/React.createElement("h3", null, title), /*#__PURE__*/React.createElement("p", null, scope)), /*#__PURE__*/React.createElement("div", {
    className: "inv-tiles"
  }, tiles));
  const chosen = signals.filter(([id]) => id !== 'review' && active.includes(id));
  const count = (n, word) => n.toLocaleString() + ' ' + word + (n === 1 ? '' : 's');
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "card inv-review"
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-review-head"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "eyebrow"
  }, "Account review"), /*#__PURE__*/React.createElement("h2", null, flagged.length.toLocaleString(), " of ", rows.length.toLocaleString(), " accounts need review"), /*#__PURE__*/React.createElement("p", null, reviewed.toLocaleString(), " of ", flagged.length.toLocaleString(), " flagged accounts have a decision.", ' ', accountDecisions.filter(d => decided[d]).map(d => decided[d] + ' ' + d.toLowerCase()).join(' · '))), /*#__PURE__*/React.createElement("label", null, "Flag inactivity from", /*#__PURE__*/React.createElement("select", {
    value: days,
    onChange: e => setDays(Number(e.target.value))
  }, accountDayChoices.map(n => /*#__PURE__*/React.createElement("option", {
    key: n,
    value: n
  }, n, " days"))))), flagged.length > 0 && /*#__PURE__*/React.createElement("progress", {
    max: flagged.length,
    value: reviewed,
    "aria-label": "Flagged accounts reviewed"
  }), /*#__PURE__*/React.createElement("div", {
    className: "inv-bands"
  }, !noSignIns && band('Last sign-in', count(enabled, 'enabled account'), /*#__PURE__*/React.createElement(React.Fragment, null, tile('active', 'Within 30 days', 'ok'), [...accountTiers].reverse().map(t => tile('idle' + t.days, t.label, t.level)), tile('never', 'Never signed in', 'high', {
    note: 'Created 30+ days ago'
  }))), band('Access', count(rows.length, 'account'), /*#__PURE__*/React.createElement(React.Fragment, null, tile('adminNoMfa', 'Admins without MFA', 'critical', {
    needs: ['03-MFA-Report.csv', '04-Admin-Roles.csv']
  }), tile('noMfa', 'Members without MFA', undefined, {
    needs: ['03-MFA-Report.csv']
  }), tile('system', 'System accounts', undefined, {
    note: 'Sync, Exchange health, Bookings'
  }), tile('admins', 'Hold admin roles', undefined, {
    needs: ['04-Admin-Roles.csv']
  }), tile('unlicensed', 'Unlicensed members'), tile('guests', 'Guests'), tile('pending', 'Invitation not accepted', 'low', {
    note: 'Invited 30+ days ago'
  }))), band('Clean-up', count(disabled, 'disabled account'), /*#__PURE__*/React.createElement(React.Fragment, null, tile('disabledClean', 'Fully cleaned up', 'ok', {
    note: 'No licenses, roles or devices',
    needs: ['04-Admin-Roles.csv', '13-Device-Summary.csv']
  }), tile('disabledLicensed', 'Still licensed', 'medium'), tile('disabledAdmin', 'Still hold admin roles', 'high', {
    needs: ['04-Admin-Roles.csv']
  }), tile('disabledDevices', 'Still own managed devices', 'medium', {
    needs: ['13-Device-Summary.csv']
  })))), !!guestOrgs.length && /*#__PURE__*/React.createElement("details", {
    className: "inv-orgs"
  }, /*#__PURE__*/React.createElement("summary", null, "Guests from ", guestOrgs.length.toLocaleString(), " outside organizations"), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Look for a former provider or partner. Filter by ", /*#__PURE__*/React.createElement("b", null, "Guest organization"), " below to list its accounts."), /*#__PURE__*/React.createElement("ul", null, guestOrgs.slice(0, 30).map(([org, o]) => /*#__PURE__*/React.createElement("li", {
    key: org
  }, /*#__PURE__*/React.createElement("b", null, org), " · ", o.n, " guest", o.n === 1 ? '' : 's', o.stale ? ' · ' + o.stale + ' inactive 90+ days or never signed in' : ''))), guestOrgs.length > 30 && /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, guestOrgs.length - 30, " more in the Guest organization filter.")), noSignIns && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Sign-in activity was unavailable for this run (it needs AuditLog.Read.All and Microsoft Entra ID P1), so inactivity signals are not shown."), companions.map(({
    file,
    label,
    src: s
  }) => /*#__PURE__*/React.createElement("p", {
    key: file,
    className: "muted"
  }, s?.canAttach ? /*#__PURE__*/React.createElement(React.Fragment, null, "Choose the original ", file, " under ", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: s.sourceId
    })
  }, "Source tables"), " to add ", label, " signals.") : /*#__PURE__*/React.createElement(React.Fragment, null, file, " is not available in this report, so ", label, " signals are not shown."))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Signals are prompts, not verdicts. Break-glass, service, shared and resource accounts often look inactive by design. Confirm with the account owner before you disable or remove anything. Sign-in dates are as of collection. Decisions stay in this browser until you save a working copy from Export. The full report to share leaves them out.")), /*#__PURE__*/React.createElement("div", {
    className: "inv-view"
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-segments",
    role: "group",
    "aria-label": "Accounts shown"
  }, /*#__PURE__*/React.createElement("button", {
    "aria-pressed": active.includes('review'),
    disabled: !flagged.length,
    onClick: () => setPicked(['review'])
  }, "Needs review", /*#__PURE__*/React.createElement("strong", null, flagged.length.toLocaleString())), /*#__PURE__*/React.createElement("button", {
    "aria-pressed": !active.length,
    onClick: () => setPicked([])
  }, "All accounts", /*#__PURE__*/React.createElement("strong", null, rows.length.toLocaleString()))), chosen.map(([id, label, test]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    className: "inv-chosen",
    "aria-label": 'Remove filter: ' + label,
    onClick: () => pick(id)
  }, label, /*#__PURE__*/React.createElement("strong", null, rows.filter(test).length.toLocaleString()), /*#__PURE__*/React.createElement("span", {
    "aria-hidden": "true"
  }, "✕")))), /*#__PURE__*/React.createElement(InventoryTable, {
    key: "users",
    ...table,
    rows: rows,
    picked: active,
    onPick: next => setPicked(typeof next === 'function' ? next(active) : next)
  }));
}

// Who and what is new since the baseline (#1461). The comparison is made during the run,
// where both lists are complete. This page only filters it, and never guesses that
// something is gone because it is missing from a list that was not read in full.
const ReportInventoryChanges = (() => {
  const cache = new WeakMap();
  const fields = {
    Assignment: 'Assignment',
    Type: 'Type',
    Scope: 'Limited to',
    Enabled: 'Turned on',
    ApplicationPermissions: 'Permissions for the whole organization',
    DelegatedPermissions: 'Permissions on behalf of every user',
    DirectoryRoles: 'Admin roles',
    ForwardsTo: 'Forwards to',
    KeepsCopy: 'Mailbox keeps a copy',
    Status: 'Status',
    Settings: 'Settings',
    Grants: 'Trust',
    UserType: 'Account type',
    SignInName: 'Sign-in name',
    Source: 'Source',
    Invitation: 'Invitation',
    Compliance: 'Compliance',
    User: 'User',
    OperatingSystem: 'Operating system'
  };
  const lists = ['ApplicationPermissions', 'DelegatedPermissions', 'DirectoryRoles', 'Grants'];
  const text = ReportChanges.text;
  const field = key => Object.hasOwn(fields, key) ? fields[key] : 'Other';
  const split = value => text(value).split(';').map(part => part.trim()).filter(Boolean);
  // A long permission list is hard to compare by eye, so a change names only the difference.
  function describe({
    change
  }, detail) {
    if (change === 'Added') return text(detail.after);
    if (change === 'Removed') return text(detail.before);
    if (!lists.includes(detail.field)) return (text(detail.before) || 'Empty') + ' → ' + (text(detail.after) || 'Empty');
    const before = split(detail.before),
      after = split(detail.after);
    const gained = after.filter(item => !before.includes(item)),
      lost = before.filter(item => !after.includes(item));
    return [gained.length && 'New: ' + gained.join(', '), lost.length && 'Gone: ' + lost.join(', ')].filter(Boolean).join('. ');
  }
  function index(model) {
    if (cache.has(model)) return cache.get(model);
    const extras = model.data.reportExtras;
    const data = extras?.schemaVersion === '1.0' ? extras.inventoryChanges : null;
    const result = data && Array.isArray(data.areas) && Array.isArray(data.changes) ? {
      areas: data.areas,
      all: data.changes,
      omitted: Number(data.omitted) || 0,
      any: data.areas.some(area => area.compared)
    } : null;
    cache.set(model, result);
    return result;
  }
  function select(source, route) {
    const query = (route.itemQuery || '').trim().toLowerCase();
    return source.all.filter(row => (!route.itemArea || row.area === route.itemArea) && (!query || [row.name, row.id, row.access, row.what, row.risk, ...[].concat(row.details || []).flatMap(d => [d.before, d.after])].some(value => text(value).toLowerCase().includes(query))));
  }
  function csv(rows, areas) {
    const label = key => areas.find(area => area.key === key)?.label || key;
    const quote = cell => {
      const raw = text(cell);
      return '"' + (/^[\t\r\n]|^\s*[=+@-]/.test(raw) ? "'" + raw : raw).replace(/"/g, '""') + '"';
    };
    return [['List', 'Change', 'Risk', 'WhatChanged', 'Name', 'Id', 'Access', 'Details'], ...rows.map(row => [label(row.area), row.change, row.risk, row.what, row.name, row.id, row.access, [].concat(row.details || []).map(d => field(d.field) + ': ' + describe(row, d)).join(' | ')])].map(cells => cells.map(quote).join(',')).join('\r\n');
  }
  return {
    index,
    select,
    csv,
    field,
    describe
  };
})();
function InventoryChangeNotes({
  areas
}) {
  const quiet = areas.filter(area => area.compared && !(area.added + area.removed + area.changed)).map(area => area.label);
  const reasons = new Map();
  for (const area of areas) if (!area.compared) reasons.set(area.reason, [...(reasons.get(area.reason) || []), area.label]);
  return /*#__PURE__*/React.createElement(React.Fragment, null, quiet.length > 0 && /*#__PURE__*/React.createElement("p", null, "No changes: ", quiet.join(', '), "."), [...reasons].map(([reason, labels]) => /*#__PURE__*/React.createElement("p", {
    key: reason,
    role: "note"
  }, "Not compared: ", labels.join(', '), ". ", reason, reason === 'The baseline has no lists' ? '. It was saved by an older version. The next comparison will have them.' : /^(Not complete|Empty)/.test(reason) ? ', so anything missing may only be unread.' : '.')));
}
function InventoryChanges({
  model,
  route,
  update
}) {
  const source = ReportInventoryChanges.index(model);
  const rows = source ? ReportInventoryChanges.select(source, route) : [];
  const pages = Math.ceil(rows.length / 25);
  const page = Math.max(0, Math.min(pages - 1, route.itemPage || 0));
  const shown = usePrintPage(page, 25);
  if (!source) return null;
  const {
    areas,
    all,
    omitted,
    any
  } = source;
  const redacted = !!model.data.redacted;
  const change = state => update({
    itemPage: 0,
    ...state
  });
  function download() {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob(['\uFEFF', ReportInventoryChanges.csv(rows, areas)], {
      type: 'text/csv;charset=utf-8'
    }));
    link.download = 'Account-and-Access-Changes.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
  return /*#__PURE__*/React.createElement("section", {
    className: "card change-list item-changes"
  }, /*#__PURE__*/React.createElement("h2", null, "Accounts, access and devices"), any && /*#__PURE__*/React.createElement("p", null, all.length ? 'Added, changed or removed since the baseline, most important first.' : 'Nothing was added, changed or removed in the lists that could be compared.', redacted && all.length > 0 && ' Names are left out of this copy.'), all.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "flex change-types",
    role: "group",
    "aria-label": "List"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    "aria-pressed": !route.itemArea,
    onClick: () => change({
      itemArea: ''
    })
  }, "All ", all.length), areas.map(area => [area, all.filter(row => row.area === area.key).length]).filter(([, count]) => count).map(([area, count]) => /*#__PURE__*/React.createElement("button", {
    key: area.key,
    className: "btn",
    "aria-pressed": route.itemArea === area.key,
    onClick: () => change({
      itemArea: area.key
    })
  }, area.label, " ", count))), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("input", {
    type: "search",
    "aria-label": "Search accounts, access and devices",
    placeholder: "Search names, roles and permissions",
    value: route.itemQuery || '',
    onChange: e => change({
      itemQuery: e.target.value
    })
  }), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: download,
    disabled: !rows.length
  }, "Export list CSV")), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("strong", {
    role: "status"
  }, rows.length, " of ", all.length, " changes"), (route.itemQuery || route.itemArea) && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => change({
      itemQuery: '',
      itemArea: ''
    })
  }, "Clear filters")), rows.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map((row, i) => {
    const details = [].concat(row.details || []).filter(Boolean);
    return /*#__PURE__*/React.createElement("details", {
      className: "change-item",
      key: shown.page + '-' + i
    }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("span", {
      className: "change-name"
    }, /*#__PURE__*/React.createElement("strong", null, row.name || row.id || 'Name not available'), /*#__PURE__*/React.createElement("small", null, [row.access, row.id !== row.name && row.id].filter(Boolean).join(' · '))), /*#__PURE__*/React.createElement("span", null, row.what), /*#__PURE__*/React.createElement("span", {
      className: "change-label",
      "data-risk": row.risk
    }, row.risk)), /*#__PURE__*/React.createElement("div", {
      className: "change-detail"
    }, /*#__PURE__*/React.createElement("small", null, areas.find(area => area.key === row.area)?.label, " · ", row.change), details.length > 0 && /*#__PURE__*/React.createElement("dl", {
      className: "item-details"
    }, details.map(detail => /*#__PURE__*/React.createElement("div", {
      key: detail.field
    }, /*#__PURE__*/React.createElement("dt", null, ReportInventoryChanges.field(detail.field)), /*#__PURE__*/React.createElement("dd", null, ReportInventoryChanges.describe(row, detail))))), redacted && /*#__PURE__*/React.createElement("p", null, "Details are left out of this copy.")));
  }), /*#__PURE__*/React.createElement(PrintLimit, {
    total: rows.length
  }), pages > 1 && /*#__PURE__*/React.createElement("div", {
    className: "flex change-pager"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => update({
      itemPage: page - 1
    })
  }, "Previous"), page + 1, " of ", pages, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: page + 1 >= pages,
    onClick: () => update({
      itemPage: page + 1
    })
  }, "Next")), omitted > 0 && /*#__PURE__*/React.createElement("p", {
    role: "note"
  }, omitted.toLocaleString(), " more changes of low importance are not listed.")), /*#__PURE__*/React.createElement(InventoryChangeNotes, {
    areas: areas
  }));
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
  decisions: 'assessment',
  'outside-access': 'inventory'
};
function findingHash(model, row, tab) {
  if (['finding', 'evidence'].includes(tab) && /^[A-Z0-9.-]+$/.test(row.checkId) && model.byCheck(row.checkId).length === 1) {
    return '#' + (tab === 'finding' ? 'check' : tab) + '/' + row.checkId;
  }
  return '#instance/' + encodeURIComponent(row.instanceId) + '/' + tab;
}

// Decide from the run's evidence, never from transient filters or search results.
// A verified companion CSV can still be opened in a Lightweight report.
const sectionsByModel = new WeakMap();
function reportSections(model) {
  if (sectionsByModel.has(model)) return sectionsByModel.get(model);
  const {
    data,
    findings,
    decisions
  } = model;
  const usable = src => src?.readable && src.rowCount > 0 && (src.canAttach || ReportAssessment.tableFor(model, src).rows?.length);
  const inventory = inventoryDatasets.map(set => ({
    set,
    src: (set.files || [set.file]).map(file => ReportInventory.source(model, file)).find(usable)
  })).filter(({
    set,
    src
  }) => src && (!set.joined || ReportOutside.build(model).length));
  const spo = SharePointReview.sources(model).filter(({
    src,
    error
  }) => !error && usable(src));
  const spoChanges = spo.some(({
    src
  }) => src.fileName === SharePointReview.names[2]);
  const {
    src,
    policies
  } = CaAnalysis.inventory(model);
  const drift = data.reportExtras?.schemaVersion === '1.0' && data.reportExtras.drift;
  const visible = {
    briefing: true,
    actions: findings.length || decisions.length,
    explore: findings.length,
    // A redacted copy has no policies. Zero records would read as a result.
    'conditional-access': !data.redacted && (policies.length || Array.isArray(data.ca) && data.ca.length || usable(src) && src.canAttach && !src.embedded && src.headers.includes('PolicyDetails') || recordedZeroPolicies(model, src)),
    sharepoint: spo.length,
    inventory: inventory.length,
    'value-opportunity': ReportValue.read(model),
    'secure-score': ReportSecureScore.read(model) || ReportSecureScore.differences(model).length,
    compliance: findings.some(row => ReportCompliance.memberships(row).length),
    changes: spoChanges || ReportInventoryChanges.index(model)?.any || !drift?.unsupported && Array.isArray(drift?.changes) || data.trendOptIn === true && Array.isArray(data.trendData) && data.trendData.length >= 2,
    assessment: true,
    guide: true
  };
  const pages = Object.fromEntries(Object.entries(pageLabels).filter(([id]) => visible[id]));
  const sections = {
    pages,
    inventory,
    spo,
    spoChanges
  };
  sectionsByModel.set(model, sections);
  return sections;
}

// The menu stays at five entries. Actions is a tab on Findings, and the pages that show what
// the tenant holds share one menu. A page that would be alone in a group gets the entry itself.
const tenantPages = [{
  view: 'conditional-access',
  text: 'Sign-in policies and who they cover'
}, {
  view: 'sharepoint',
  text: 'Sites, sharing and broad access'
}, {
  view: 'inventory',
  text: 'Users, groups, devices, mailboxes and apps'
}, {
  view: 'inventory',
  tab: 'outside-access',
  label: 'Outside access',
  text: 'Guests, partners and apps from outside'
}, {
  view: 'value-opportunity',
  text: 'Licensed features that are not in use'
}, {
  view: 'secure-score',
  text: 'What Microsoft measures on devices and in Active Directory'
}];
const tenantItems = ({
  pages,
  inventory
}) => tenantPages.filter(({
  view,
  tab
}) => pages[view] && (!tab || inventory.some(({
  set
}) => set.id === tab))).map(item => ({
  label: pages[item.view],
  ...item
}));
function reportMenu(sections) {
  const {
    pages
  } = sections;
  const page = view => pages[view] && {
    view,
    label: pages[view]
  };
  const tenant = tenantItems(sections);
  return [page('briefing'), pages.explore ? {
    ...page('explore'),
    also: 'actions'
  } : page('actions'), tenant.length > 1 ? {
    label: 'Tenant',
    items: tenant
  } : tenant[0], page('compliance'), page('changes')].filter(Boolean);
}
function parseReportHash(model) {
  const {
    pages
  } = reportSections(model);
  const start = model.data.reportExtras?.run?.compact && pages.explore ? 'explore' : 'briefing';
  const [raw, query] = location.hash.slice(1).split('?');
  const [name, token, segment] = raw.split('/');
  const params = new URLSearchParams(query);
  const legacy = Object.hasOwn(oldSections, name);
  const requested = Object.hasOwn(pageLabels, name) ? name : legacy ? oldSections[name] : start;
  const view = Object.hasOwn(pages, requested) ? requested : start;
  const route = {
    view
  };
  if (requested !== view) route.redirect = true;else if (legacy) route.anchor = name;
  if (name.startsWith('roadmap-')) route.lane = name === 'roadmap-next' ? 'soon' : name.slice(8);
  if (['permissions', 'decisions', 'outside-access'].includes(name)) route.tab = name;
  if (name.startsWith('identity-') || name === 'appendix') route.tab = 'tenant';
  const direct = ['check', 'evidence', 'instance'].includes(name);
  if (!direct && !params.has('check') && !name.startsWith('finding-row-')) return route;
  if (direct || name.startsWith('finding-row-')) route.view = pages.explore ? 'explore' : start;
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
    view: pages.explore ? 'explore' : start,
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
  const initialAddress = r => r.redirect || !location.hash ? address(r) : location.hash;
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
    write(true, initialAddress(current().route));
    function backForward() {
      const index = history.state?.reportPage;
      if (current()?.hash === location.hash && index === at.current) return;
      stash();
      if (Number.isInteger(index) && entries.current[index]?.hash === location.hash) restore(index);else {
        const next = {
          route: parseReportHash(model)
        };
        entries.current.splice(++at.current, Infinity, next);
        write(true, initialAddress(next.route));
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
    if (!Object.hasOwn(reportSections(model).pages, view)) return;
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

// Who outside the organization has a way in, and is it still used. Every path is
// grouped by the outside party behind it: a mail domain, a publisher tenant, or both
// when an app or partner group ties them together. The reviewer marks each party.
// Marks are private working-copy state: finalized copies drop them.
const outsideMarks = ['Current', 'Former', 'Unknown'];
const ReportOutside = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const split = v => ReportAssessment.text(v).split(/[;,]/).map(s => s.trim()).filter(Boolean);
  const plural = (n, word) => n.toLocaleString() + ' ' + word + (n === 1 ? '' : 's');
  // Unrelated people share these domains, so each one is grouped and named as personal mail. The build adds
  // the list from controls/consumer-mail-domains.json, which the forwarding checks use too (#1412).
  const services = new Set(consumerMail.domains),
    family = new RegExp('^(' + consumerMail.families.join('|') + ')\\.[a-z]{2,3}(\\.[a-z]{2})?$');
  const consumer = d => services.has(d) || family.test(d);
  // Entra's name for a tenant that nobody named.
  const unnamed = /^default directory$/i;
  // The owner tenant of every app that someone registered with a personal Microsoft account. Its apps have nothing else in common.
  const personalApps = '9188040d-6c67-4c5b-b112-36a304b66dad';
  // The first level names what the party holds today. A way to get there has its own label, see build.
  const levels = ['Administers the tenant', 'Reaches mail, chats or files', 'Limited access', 'Contact only'];
  const removal = {
    'Guest account': 'Delete the guest account, or block sign-in first if you are not sure.',
    'Account': 'Confirm who uses this account, then disable it and remove its roles.',
    'Enterprise app': 'Delete the enterprise app, or turn off sign-in for it first and watch for a week.',
    'Partner group': 'Remove the partner’s roles in the Microsoft 365 admin center, under Settings, Partner relationships.',
    'Mail forward': 'Remove the forward or rule.',
    'Mail connector': 'Turn the connector off, then delete it once mail still flows.',
    'Notification address': 'Replace the address with one inside the organization.',
    'Spam filter exception': 'Remove the entry from the allowed senders of the anti-spam policy.',
    'Cross-tenant setting': 'Delete the organization from the cross-tenant access settings.',
    'File sharing': 'Remove the person from the shared files and sites.'
  };

  // Whether a domain is one of these names, or starts one: vendor.com and vendor.co.uk both carry the name of Vendor Ltd.
  const squeeze = v => lower(v).replace(/[^a-z0-9]/g, '');
  const carries = (d, names) => {
    const labels = d.split('.'),
      word = squeeze(labels.at(labels.length > 2 && labels.at(-1).length === 2 ? -3 : -2));
    return names.some(name => lower(name) === d || word.length > 2 && squeeze(name).startsWith(word));
  };
  function paths(model) {
    const {
      json,
      address,
      domain
    } = ReportReach;
    const read = file => {
      const {
        rows
      } = ReportInventory.records(model, ReportInventory.source(model, file));
      return rows || [];
    };
    const checks = id => model.findings.filter(row => ptBaseId(row.checkId) === id);
    const list = v => [].concat(v || []).filter(Boolean);
    const own = ReportReach.ownDomains(model);
    const homeTenant = lower(read('01-Tenant-Info.csv')[0]?.TenantId);
    const out = [];
    const add = (keys, type, name, detail, more = {}) => {
      const known = keys.map(lower).filter(k => k && !own.has(k) && k !== homeTenant);
      if (known.length) out.push({
        keys: known,
        type,
        name: ReportAssessment.text(name),
        detail,
        level: 2,
        added: null,
        used: null,
        ...more
      });
    };
    const at = ReportInventory.time;
    const record = (tab, row) => ({
      tab,
      ordinals: [row.$ordinal]
    });
    const partners = read('04-Admin-Roles.csv').filter(r => /^partnergroup$/i.test(r.MemberType));
    const roleOf = ReportReach.roles(model);
    // A reader role changes nothing. An eligible role counts, with a note, because its holder can activate it.
    const administers = names => names.some(role => role && !ReportReach.reader(role));
    const standing = (held, on, name) => ({
      ...(held.admin && on ? {
        level: 0
      } : held.eligible && on ? {
        level: 0,
        eligible: true
      } : {
        level: 2
      }),
      why: name + (!on ? ' can’t sign in' : held.admin || held.eligible ? ' holds ' + held.names.filter(role => !ReportReach.reader(role.replace(/ \(eligible\)$/, ''))).join(', ') : held.names.length ? ' holds only ' + held.names.join(', ') : ' has no admin role')
    });
    const members = [];
    for (const r of read('27-User-Inventory.csv')) {
      const held = roleOf(r);
      const outside = /#ext#/i.test(r.UserPrincipalName);
      if (!outside && !/^guest$/i.test(r.UserType)) {
        members.push([r, held.names, standing(held, ReportInventory.yes(r.AccountEnabled), 'The account ' + (r.DisplayName || r.UserPrincipalName))]);
        continue;
      }
      const home = ReportAccounts.guestOrg({
        ...r,
        UserType: 'Guest'
      });
      const off = !ReportInventory.yes(r.AccountEnabled);
      add([home], 'Guest account', r.DisplayName || r.UserPrincipalName, [held.names.join(', '), off && 'Sign-in blocked', /^member$/i.test(r.UserType) && 'Counted as a member', /^pendingacceptance$/i.test(r.ExternalUserState) && 'Invitation not accepted'].filter(Boolean).join(' · '), {
        ...standing(held, !off, 'The guest ' + (r.DisplayName || r.UserPrincipalName)),
        added: at(r.CreatedDateTime),
        used: at(r.LastActivityDateTime) ?? at(r.LastSignInDateTime),
        dated: !/^unavailable$/i.test(r.SignInDataStatus),
        records: record('users', r)
      });
    }
    const apps = read('06b-Enterprise-Apps.csv').filter(r => /^outside publisher$/i.test(r.Origin) && !ReportInventory.yes(r.IsAssessmentApp)).map(r => {
      const hobby = lower(r.PublisherTenantId) === personalApps;
      return {
        r,
        hobby,
        id: hobby ? r.AppId : r.PublisherTenantId,
        home: !hobby && r.PublisherName && split(r.Domains)[0],
        publisher: r.VerifiedPublisher || (unnamed.test(r.PublisherName) ? '' : r.PublisherName)
      };
    });
    // The addresses of an app are only a claim, and unrelated vendors list the same developer, tunnel or hosting
    // service. A domain that several publishers list links the ones whose name it carries and nobody else.
    const listed = new Map(),
      names = new Map();
    for (const {
      r,
      hobby,
      id,
      home,
      publisher
    } of apps) {
      if (!names.has(id)) names.set(id, new Set());
      if (!hobby) for (const name of [home, publisher]) if (name) names.get(id).add(name);
      for (const d of split(r.Domains).map(lower)) listed.set(d, (listed.get(d) || new Set()).add(id));
    }
    for (const {
      r,
      hobby,
      id,
      home,
      publisher
    } of apps) {
      const can = ReportPermissions.app(r),
        title = r.DisplayName || r.AppId;
      // The exported lists keep the names of the permissions behind each statement.
      const access = [r.DirectoryRoles, ...ReportPermissions.groups(ReportPermissions.split(r.ApplicationPermissions)).filter(g => g.items[0].effect).map(g => g.label + ': ' + g.items.map(p => p.name).join(', ')), !can.admin.length && (!r.ApplicationPermissions || !can.high) && can.label, can.off && 'Turned off'].filter(Boolean).join(' · ');
      const domains = split(r.Domains).map(lower).filter(d => listed.get(d).size === 1 || carries(d, [...names.get(id)]));
      add([id, ...domains], 'Enterprise app', title, access, {
        label: hobby ? title + ', published from a personal account' : publisher,
        home,
        level: can.off ? 2 : ['role', 'takeover', 'lockout'].includes(can.kind) ? 0 : can.high ? 1 : 2,
        could: !can.off && ['takeover', 'lockout'].includes(can.kind) && can.kind,
        app: r,
        why: 'The app ' + title + ' ' + (can.off ? 'is turned off' : can.why || 'has permissions that were not read'),
        added: at(r.CreatedDateTime) ?? at(r.FirstGrantDateTime),
        used: at(r.LastSignInDateTime),
        dated: /^available$/i.test(r.SignInDataStatus),
        records: record('enterprise-apps', r)
      });
    }
    const partner = checks('ENTRA-GDAP-001')[0];
    const groups = list(json(partner?.evidence?.raw)?.PartnerGroups);
    for (const g of groups) add([g.PartnerTenantId, g.PartnerDomain], 'Partner group', g.Name, (g.LegacyDap ? 'Legacy delegated admin, no end date · ' : '') + list(g.Roles).join(', '), {
      level: g.LegacyDap || !list(g.Roles).length || administers(list(g.Roles)) ? 0 : 2,
      why: 'The partner group ' + g.Name + (g.LegacyDap ? ' has legacy delegated admin access with no end date' : list(g.Roles).length ? ' holds ' + list(g.Roles).join(', ') : ' has admin access'),
      findingId: partner.instanceId
    });
    if (!groups.length) for (const r of partners) add([r.HomeTenantId], 'Partner group', r.MemberDisplayName, r.RoleName, {
      level: administers([r.RoleName]) ? 0 : 2,
      why: 'The partner group ' + r.MemberDisplayName + ' holds ' + r.RoleName,
      records: record('roles', r)
    });
    const activity = read('11d-Outside-Activity.csv');
    const {
      list: forwards,
      traced
    } = ReportReach.forwards(model);
    const set = new Map(activity.filter(r => r.RecordType === 'ForwardChange').map(r => [address(r.OutsideParty), r]));
    for (const f of forwards) {
      const mail = traced.get(f.to);
      add([domain(f.to)], 'Mail forward', f.to, f.kind === 'flow' ? "Mail flow rule '" + f.rule + "'" : (f.kind === 'rule' ? "Inbox rule '" + f.rule + "'" : 'All mail') + ' of ' + f.account, {
        level: 1,
        why: (f.kind === 'flow' ? "The mail flow rule '" + f.rule + "'" : f.kind === 'rule' ? "The inbox rule '" + f.rule + "' of " + f.account : 'The mailbox ' + f.account) + ' sends mail to ' + f.to,
        added: at(set.get(f.to)?.FirstSeen),
        used: at(mail?.LastSeen),
        dated: mail?.State === 'Recorded',
        records: f.box ? record('mailboxes', f.box) : null,
        findingId: f.finding?.instanceId
      });
    }
    const shared = new Map();
    for (const r of activity) if (['FileAccess', 'Sharing'].includes(r.RecordType) && domain(r.OutsideParty)) {
      const item = shared.get(address(r.OutsideParty)) || {
        rows: []
      };
      item.rows.push(r);
      shared.set(address(r.OutsideParty), item);
    }
    for (const [who, {
      rows
    }] of shared) add([domain(who)], 'File sharing', who, plural(rows.length, 'recorded item') + ' in the last ' + rows[0].Days + ' days', {
      used: Math.max(...rows.map(r => at(r.LastSeen) ?? 0)) || null,
      dated: true,
      records: {
        tab: 'outside',
        ordinals: rows.map(r => r.$ordinal)
      }
    });
    for (const r of read('10-Mail-Flow.csv')) {
      if (!/connector$/i.test(r.ItemType)) continue;
      const found = [...ReportAssessment.text(r.Details).matchAll(/(?:SenderDomains|RecipientDomains|SmartHosts|TlsSenderCertificateName)=([^;]*)/g)].flatMap(m => m[1].split(',')).map(d => lower(d).replace(/^smtp:/, '').replace(/^\*\.?/, '')).filter(d => /^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(d) && !/^[\d.]+$/.test(d));
      // A connector for one recipient domain only carries mail addressed to it. One for every domain passes all outgoing mail.
      const everything = /^outbound/i.test(r.ItemType) && /RecipientDomains=[^;]*\*(?!\.)/.test(r.Details);
      for (const d of new Set(found)) add([d], 'Mail connector', r.Name, (/^inbound/i.test(r.ItemType) ? 'Sends mail in' : everything ? 'Carries all outgoing mail' : 'Receives mail addressed to it') + (/^disabled$/i.test(r.Status) ? ' · Turned off' : ''), {
        level: everything ? 1 : 2,
        why: 'The connector ' + r.Name + (/^inbound/i.test(r.ItemType) ? ' lets its mail in' : everything ? ' carries all outgoing mail' : ' only carries mail addressed to it')
      });
    }
    const tenant = read('01-Tenant-Info.csv')[0] || {};
    for (const [key, what] of [['TechnicalNotificationMails', 'Technical notices from Microsoft'], ['SecurityNotificationMails', 'Security notices from Microsoft']]) for (const mail of split(tenant[key])) add([domain(mail)], 'Notification address', mail, what, {
      level: 3
    });
    for (const row of checks('DEFENDER-OUTBOUND-001')) for (const mail of list(json(row.evidence?.raw)?.Recipients)) add([domain(mail)], 'Notification address', mail, /^BCC/i.test(row.setting) ? 'Gets a copy of suspicious outbound mail' : 'Outbound spam notices', {
      level: /^BCC/i.test(row.setting) ? 1 : 3,
      why: /^BCC/i.test(row.setting) ? mail + ' gets a copy of suspicious outbound mail' : null,
      findingId: row.instanceId
    });
    for (const row of checks('COMPLIANCE-ALERTPOLICY-001')) for (const item of list(json(row.evidence?.raw)?.Recipients)) add([domain(item.Address)], 'Notification address', item.Address, "Alerts from the policy '" + item.Policy + "'", {
      level: 3,
      findingId: row.instanceId
    });
    for (const row of checks('DEFENDER-ANTISPAM-002')) {
      const saved = json(row.evidence?.raw);
      // The tenant's own domains are not outside parties (#1454).
      const own = list(saved?.Groups?.OwnDomains);
      for (const item of [...list(saved?.Domains).filter(d => !own.includes(d)), ...list(saved?.Senders)]) add([domain(item) || lower(item)], 'Spam filter exception', item, 'Mail skips spam filtering, ' + saved.Policy, {
        level: 3,
        findingId: row.instanceId
      });
    }
    for (const row of checks('ENTRA-XTAP-002')) for (const item of list(json(row.evidence?.raw)?.Partners)) add([item.TenantId], 'Cross-tenant setting', item.TenantId, list(item.Grants).join(', ') || 'Has its own access settings', {
      level: 2,
      findingId: row.instanceId
    });
    return {
      out,
      members
    };
  }

  // Paths that share a domain or a tenant belong to one party. An app's domains join its publisher to its guests.
  function build(model) {
    const {
      out,
      members
    } = paths(model);
    const parent = new Map();
    const root = k => {
      if (!parent.has(k)) parent.set(k, k);
      while (parent.get(k) !== k) k = parent.get(k);
      return k;
    };
    for (const p of out) for (const k of p.keys.slice(1)) parent.set(root(k), root(p.keys[0]));
    // A guest from mail.vendor.example belongs to vendor.example when another path already names that domain.
    const known = new Set(out.flatMap(p => p.keys).filter(k => k.includes('.')));
    for (const d of known) for (let rest = d.slice(d.indexOf('.') + 1); rest.includes('.'); rest = rest.slice(rest.indexOf('.') + 1)) if (known.has(rest)) parent.set(root(d), root(rest));
    const parties = new Map();
    for (const p of out) {
      const key = root(p.keys[0]);
      if (!parties.has(key)) parties.set(key, {
        keys: new Set(),
        paths: []
      });
      const party = parties.get(key);
      p.keys.forEach(k => party.keys.add(k));
      party.paths.push(p);
    }
    const asOf = ReportInventory.asOf(model);
    const rows = [...parties.values()].map(party => {
      const keys = [...party.keys].sort();
      const domains = keys.filter(k => k.includes('.'));
      // The domain that most paths use names the party, then the publisher's own domain, then its name, then the tenant ID.
      const uses = d => party.paths.filter(p => p.keys.includes(d) && p.type !== 'Enterprise app').length;
      const home = new Set(party.paths.map(p => p.home).filter(Boolean)),
        prefix = d => /\.onmicrosoft\.(com|us)$/.test(d),
        country = d => /\.[a-z]{2}$/.test(d);
      const label = party.paths.find(p => p.label)?.label;
      // A publisher often lists many domains. The one that carries its name says most, and vendor.com says more than vendor.de.
      const own = d => carries(d, [label, ...home].filter(Boolean));
      const main = domains.sort((a, b) => uses(b) - uses(a) || prefix(a) - prefix(b) || home.has(b) - home.has(a) || own(b) - own(a) || country(a) - country(b) || a.length - b.length || (a < b ? -1 : 1))[0];
      const personal = !!main && consumer(main);
      return {
        keys,
        personal,
        domains,
        paths: party.paths,
        name: personal ? 'Personal mail accounts (' + main + ')' : main ? main + (label ? ' (' + label + ')' : '') : label || 'Tenant ' + keys[0]
      };
    });
    // A former provider often leaves ordinary accounts behind that carry its name. A name match is
    // only a hint, so the row says when nothing but a name supports its highest access.
    for (const row of rows) {
      if (row.personal) continue;
      const words = [...new Set(row.domains.map(d => d.split('.').at(/\.(co|com|org|net)\.[a-z]{2}$/.test(d) ? -3 : -2)))].filter(w => w && w.length > 3);
      for (const [r, held, access] of members) {
        const text = lower(r.DisplayName) + ' ' + lower(r.UserPrincipalName).split('@')[0];
        if (!words.some(w => new RegExp('(^|[^a-z0-9])' + w.replace(/[^a-z0-9]/g, '\\$&') + '([^a-z0-9]|$)').test(text))) continue;
        row.paths.push({
          type: 'Account',
          name: r.DisplayName || r.UserPrincipalName,
          detail: ['Name matches this party', held.join(', '), !ReportInventory.yes(r.AccountEnabled) && 'Sign-in blocked'].filter(Boolean).join(' · '),
          ...access,
          hint: true,
          added: ReportInventory.time(r.CreatedDateTime),
          used: ReportInventory.time(r.LastActivityDateTime) ?? ReportInventory.time(r.LastSignInDateTime),
          dated: !/^unavailable$/i.test(r.SignInDataStatus),
          records: {
            tab: 'users',
            ordinals: [r.$ordinal]
          }
        });
      }
    }
    const day = ReportInventory.day;
    for (const row of rows) {
      row.paths.sort((a, b) => a.level - b.level || (b.used ?? 0) - (a.used ?? 0) || ReportInventory.collator.compare(a.name, b.name));
      row.$level = Math.min(...row.paths.map(p => p.level));
      row.$guess = row.paths.every(p => p.hint || p.level > row.$level);
      // Holding a role today is not the same as being able to get one, so the label says which it is.
      const top = row.paths.filter(p => p.level === row.$level),
        active = top.filter(p => !p.could && !p.eligible),
        could = kind => top.filter(p => p.could === kind);
      const [reason, label] = [[active], [could('takeover'), 'takeover'], [top.filter(p => p.eligible)], [could('lockout'), 'lockout']].find(([found]) => found.length);
      row.$could = label || '';
      row.$access = label ? ReportPermissions.kinds[label].label : levels[row.$level];
      row.$eligible = row.$level === 0 && !label && !active.length;
      // Someone who holds a small role may also have an app that could take over, so that is said as well.
      const first = reason.find(p => !p.hint) || reason[0],
        second = could('takeover').find(p => p !== first),
        rest = top.length - (!label && second ? 2 : 1);
      row.$why = [first, !label && second].filter(Boolean).map(p => (p.why || [p.type + ' ' + p.name, p.detail].filter(Boolean).join(': ')) + '. ').join('').trim() + (rest && row.$level < 2 ? ' ' + plural(rest, 'more way') + ' in with this level of access.' : '');
      const times = row.paths.flatMap(p => [p.added, p.used]).filter(t => t != null);
      const used = row.paths.map(p => p.used).filter(t => t != null);
      row.$first = times.length ? Math.min(...times) : null;
      row.$last = used.length ? Math.max(...used) : null;
      // Quiet needs a source that would have shown use. A path without dates proves nothing.
      row.$quiet = row.paths.some(p => p.dated) && (row.$last == null ? row.$first == null || asOf - row.$first > 90 * day : asOf - row.$last > 90 * day);
      const types = new Map();
      for (const p of row.paths) types.set(p.type, (types.get(p.type) || 0) + 1);
      row.$types = [...types].map(([type, n]) => n > 1 ? type + ' × ' + n : type);
    }
    rows.sort((a, b) => a.$level - b.$level || b.paths.length - a.paths.length || ReportInventory.collator.compare(a.name, b.name));
    rows.forEach((row, i) => {
      row.$ordinal = i + 1;
    });
    return rows;
  }

  // A mark is found by any domain or tenant of the party, so it survives a newly discovered link between two of them.
  function marks(overrides) {
    const saved = overrides?.outsideParties || {};
    const clean = item => item && typeof item === 'object' && (outsideMarks.includes(item.mark) || typeof item.note === 'string') ? {
      mark: outsideMarks.includes(item.mark) ? item.mark : '',
      note: typeof item.note === 'string' ? item.note.slice(0, 1000) : '',
      reviewedOn: typeof item.reviewedOn === 'string' ? item.reviewedOn.slice(0, 10) : ''
    } : null;
    return row => {
      for (const key of row.keys) if (Object.hasOwn(saved, key)) {
        const item = clean(saved[key]);
        if (item) return item;
      }
      return {
        mark: '',
        note: '',
        reviewedOn: ''
      };
    };
  }
  const cache = new WeakMap();
  function cached(model) {
    const loaded = [...ReportAssessment.attached(model).keys()].join();
    const hit = cache.get(model);
    if (hit?.loaded === loaded) return hit.rows;
    const rows = build(model);
    cache.set(model, {
      loaded,
      rows
    });
    return rows;
  }
  return {
    build: cached,
    marks,
    levels,
    removal
  };
})();

// Added to last use on one axis for all parties, so the times a provider was active stand out.
function OutsideTimeline({
  row,
  from,
  to
}) {
  if (row.$first == null) return /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "No dates");
  const pos = t => Math.max(0, Math.min(100, (t - from) / Math.max(1, to - from) * 100));
  const start = pos(row.$first),
    end = pos(row.$last ?? row.$first);
  const text = ReportInventory.date(new Date(row.$first).toISOString()) + ' to ' + (row.$last == null ? 'no recorded use' : ReportInventory.date(new Date(row.$last).toISOString()));
  return /*#__PURE__*/React.createElement("span", {
    className: "out-line",
    role: "img",
    "aria-label": text,
    title: text
  }, /*#__PURE__*/React.createElement("span", {
    style: {
      left: start + '%',
      width: Math.max(1.5, end - start) + '%'
    },
    "data-quiet": row.$quiet || undefined
  }));
}
function OutsideDetail({
  row,
  mark,
  save,
  navigate,
  openFinding
}) {
  const [note, setNote] = useState(mark.note);
  const date = t => t == null ? null : new Date(t).toISOString().slice(0, 10);
  return /*#__PURE__*/React.createElement("div", {
    className: "out-detail"
  }, /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table",
    role: "region",
    tabIndex: 0,
    "aria-label": 'Ways in for ' + row.name
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Way in"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Name"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "What it allows"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Added"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Last used"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Source"))), /*#__PURE__*/React.createElement("tbody", null, row.paths.map((p, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, /*#__PURE__*/React.createElement("td", null, p.type), /*#__PURE__*/React.createElement("td", null, p.name), /*#__PURE__*/React.createElement("td", null, p.app ? /*#__PURE__*/React.createElement(AppAccess, {
    row: p.app,
    brief: true
  }) : p.detail || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—")), /*#__PURE__*/React.createElement("td", null, date(p.added) || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Not recorded")), /*#__PURE__*/React.createElement("td", null, date(p.used) || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, p.dated ? 'None recorded' : 'Not recorded')), /*#__PURE__*/React.createElement("td", null, p.records ? /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('inventory', {
      tab: p.records.tab,
      focus: {
        ordinals: p.records.ordinals,
        title: p.type + ' of ' + row.name,
        from: 'From Outside access'
      }
    })
  }, "View record", /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " of ", p.name)) : p.findingId ? /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => openFinding(p.findingId, 'finding', [p.findingId])
  }, "Open finding", /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " for ", p.name)) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—"))))))), /*#__PURE__*/React.createElement("form", {
    className: "inv-note",
    onSubmit: e => {
      e.preventDefault();
      save(row, {
        mark: mark.mark,
        note
      });
    }
  }, /*#__PURE__*/React.createElement("label", null, "Review note", /*#__PURE__*/React.createElement("textarea", {
    value: note,
    maxLength: 1000,
    rows: 2,
    onChange: e => setNote(e.target.value),
    placeholder: "Contract, contact or end date"
  })), /*#__PURE__*/React.createElement("button", {
    className: "btn"
  }, "Save note")));
}

// Everything a party marked Former still holds, with what to do about each path.
function OutsideRemoval({
  rows
}) {
  const items = rows.flatMap(row => row.paths.map(p => [row.name, p.type, p.name, p.detail, ReportOutside.removal[p.type] + (p.hint ? ' It is listed only because of its name.' : '')]));
  const headers = ['Outside party', 'Way in', 'Name', 'What it allows', 'What to do'];
  return /*#__PURE__*/React.createElement("section", {
    className: "card out-removal",
    "aria-label": "Removal list"
  }, /*#__PURE__*/React.createElement("div", {
    className: "inv-review-head"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h2", null, "Removal list: ", items.length.toLocaleString(), " ", items.length === 1 ? 'item' : 'items'), /*#__PURE__*/React.createElement("p", null, "Everything that parties marked Former still hold. Check each one with its owner before you remove it.")), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportAssessment.download(ReportAssessment.csv(headers, items), 'Outside-access-removal-list.csv')
  }, "Export removal list")), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table",
    role: "region",
    tabIndex: 0,
    "aria-label": "Removal list"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, headers.map(h => /*#__PURE__*/React.createElement("th", {
    key: h,
    scope: "col"
  }, h)))), /*#__PURE__*/React.createElement("tbody", null, items.map((cells, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, cells.map((c, j) => /*#__PURE__*/React.createElement("td", {
    key: j
  }, c || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—")))))))));
}
function OutsideAccess({
  model,
  route,
  navigate,
  openFinding,
  set,
  overrides,
  updateWork,
  notify,
  preferences,
  setPreferences
}) {
  const rows = useMemo(() => ReportOutside.build(model), [model.data]);
  const markOf = useMemo(() => ReportOutside.marks(overrides), [overrides]);
  const save = (row, {
    mark,
    note
  }) => {
    const next = {
      ...(overrides?.outsideParties || {})
    };
    row.keys.forEach(key => delete next[key]);
    if (mark || note.trim()) next[row.keys[0]] = {
      mark,
      note: note.trim(),
      reviewedOn: new Date().toISOString().slice(0, 10)
    };
    updateWork({
      overrides: {
        ...overrides,
        outsideParties: next
      }
    });
    notify('Outside access review updated. Save a working copy to keep it.');
  };
  const to = ReportInventory.asOf(model);
  const from = Math.min(to - 365 * ReportInventory.day, ...rows.map(r => r.$first).filter(t => t != null));
  const month = t => new Date(t).toLocaleDateString('en', {
    month: 'short',
    year: 'numeric',
    timeZone: 'UTC'
  });
  const iso = t => t == null ? '' : new Date(t).toISOString();
  const columns = useMemo(() => [{
    key: 'name',
    label: 'Outside party'
  }, {
    key: '$mark',
    label: 'Relationship',
    value: r => markOf(r).mark || 'Not reviewed',
    render: r => /*#__PURE__*/React.createElement("select", {
      className: "inv-decision",
      "aria-label": 'Relationship with ' + r.name,
      value: markOf(r).mark,
      "data-decision": {
        Current: 'Keep',
        Former: 'Remove',
        Unknown: 'Investigate'
      }[markOf(r).mark],
      onChange: e => save(r, {
        mark: e.target.value,
        note: markOf(r).note
      })
    }, /*#__PURE__*/React.createElement("option", {
      value: ""
    }, "Not reviewed"), outsideMarks.map(m => /*#__PURE__*/React.createElement("option", {
      key: m
    }, m)))
  }, {
    key: '$level',
    label: 'Highest access',
    value: r => r.$access,
    sortValue: r => -r.$level - (r.$could ? .5 : 0),
    type: 'number',
    render: r => /*#__PURE__*/React.createElement("div", {
      className: "perm-cell"
    }, /*#__PURE__*/React.createElement(PermissionLevel, {
      level: ['critical', 'high', 'low', 'info'][r.$level]
    }, r.$access), r.$guess ? /*#__PURE__*/React.createElement("small", null, " by account name only") : r.$eligible && /*#__PURE__*/React.createElement("small", null, " after activating a role"), /*#__PURE__*/React.createElement("small", {
      className: "perm-why"
    }, /*#__PURE__*/React.createElement(PermissionText, {
      text: r.$why
    })))
  }, {
    key: '$types',
    label: 'Ways in',
    type: 'number',
    value: r => r.$types,
    sortValue: r => r.paths.length
  }, {
    key: '$line',
    label: 'Active from ' + month(from) + ' to ' + month(to),
    type: 'number',
    sortValue: r => r.$first,
    value: r => r.$first == null ? 'No dates' : ReportInventory.date(iso(r.$first)) + ' to ' + (r.$last == null ? 'no recorded use' : ReportInventory.date(iso(r.$last))),
    render: r => /*#__PURE__*/React.createElement(OutsideTimeline, {
      row: r,
      from,
      to
    })
  }, {
    key: '$first',
    label: 'First seen',
    type: 'date',
    value: r => iso(r.$first)
  }, {
    key: '$last',
    label: 'Last used',
    type: 'date',
    value: r => iso(r.$last),
    render: r => r.$last == null ? /*#__PURE__*/React.createElement("span", {
      className: "muted"
    }, r.paths.some(p => p.dated) ? 'None recorded' : 'Not recorded') : ReportInventory.date(iso(r.$last))
  }, {
    key: '$domains',
    label: 'Domains',
    value: r => r.domains,
    hidden: true
  }], [markOf, overrides, from, to]);
  const facets = useMemo(() => columns.filter(c => ['$level', '$mark'].includes(c.key)), [columns]);
  const signals = useMemo(() => [['admin', 'Administers or could take over', r => r.$level === 0, 'critical'], ['data', 'Reaches mail, chats or files', r => r.$level === 1, 'high'], ['quiet', 'Not used in 90 days', r => r.$quiet, 'medium'], ['former', 'Marked Former', r => markOf(r).mark === 'Former', 'medium'], ['open', 'Not reviewed', r => !markOf(r).mark]], [markOf]);
  const missing = [['27-User-Inventory.csv', 'guests', 'User Inventory'], ['06b-Enterprise-Apps.csv', 'enterprise apps', 'Enterprise Apps'], ['04-Admin-Roles.csv', 'partner roles', 'Admin Roles'], ['11d-Outside-Activity.csv', 'mail and file activity', 'Outside Activity'], ['10-Mail-Flow.csv', 'mail connectors', 'Mail Flow']].filter(([file,, collector]) => !ReportInventory.records(model, ReportInventory.source(model, file)).rows && !ReportReach.empty(model, collector)).map(([, label]) => label);
  const table = {
    id: set.id,
    title: set.label,
    preferences,
    setPreferences,
    columns,
    navigate,
    facets,
    signals,
    exportExtra: {
      headers: ['Reason for the highest access', 'Review note', 'Reviewed on', 'Every way in'],
      cells: r => [r.$why, markOf(r).note, markOf(r).reviewedOn, r.paths.map(p => p.type + ': ' + p.name).join('; ')]
    },
    detail: row => /*#__PURE__*/React.createElement(OutsideDetail, {
      key: row.keys[0],
      row,
      mark: markOf(row),
      save,
      navigate,
      openFinding
    })
  };
  const former = rows.filter(r => markOf(r).mark === 'Former');
  if (route.focus) return /*#__PURE__*/React.createElement(InventoryFocus, {
    focus: route.focus,
    rows,
    set,
    navigate
  }, focused => /*#__PURE__*/React.createElement(InventoryTable, {
    ...table,
    ...focused
  }));
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Every outside organization with a way into this tenant, with all the ways grouped together. Mark each one Current, Former or Unknown. Parties marked Former fill a removal list at the bottom. Marks stay in this browser until you save a working copy from Export."), missing.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "This list is incomplete. Not in this report: ", missing.join(', '), "."), /*#__PURE__*/React.createElement(InventoryTable, {
    ...table,
    rows: rows
  }), former.length > 0 && /*#__PURE__*/React.createElement(OutsideRemoval, {
    rows: former
  }), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Partner groups, connectors and allow-list entries carry no dates in Microsoft 365. Sign-in dates are as of collection."));
}

// What an app permission lets the app do, in plain words. The two strongest groups follow
// controls/tier0-permissions.json (Tier 0 and Tier 1), and a test keeps the names in step.
// Each effect completes the sentence "The app can ...", strongest first within its group.
const ReportPermissions = (() => {
  const kinds = {
    role: {
      level: 'critical',
      label: 'Administers the tenant'
    },
    takeover: {
      level: 'critical',
      label: 'Could take over the tenant'
    },
    lockout: {
      level: 'critical',
      label: 'Could lock everyone out'
    },
    data: {
      level: 'high',
      label: 'Can change anyone’s mail, chats or files'
    },
    send: {
      level: 'high',
      label: 'Can send mail as anyone'
    },
    read: {
      level: 'medium',
      label: 'Can read anyone’s mail, chats or files'
    },
    write: {
      level: 'low',
      label: 'Can change other data'
    },
    other: {
      level: 'info',
      label: 'Other permissions'
    },
    user: {
      level: 'info',
      label: 'Acts for signed-in users'
    },
    none: {
      level: 'info',
      label: 'No permissions'
    }
  };
  const order = Object.keys(kinds);
  const known = new Map();
  const add = (kind, effect, names) => names.split(' ').forEach(name => known.set(name.toLowerCase(), {
    kind,
    effect,
    rank: known.size
  }));
  add('takeover', 'give any account any admin role', 'RoleManagement.ReadWrite.Directory RoleAssignmentSchedule.ReadWrite.Directory');
  add('takeover', 'make any account eligible for any admin role', 'RoleEligibilitySchedule.ReadWrite.Directory');
  add('takeover', 'give itself any other permission', 'AppRoleAssignment.ReadWrite.All');
  add('takeover', 'sign in as any other app and use its permissions', 'Application.ReadWrite.All Application.ReadUpdate.All');
  add('takeover', 'loosen the consent rules to get more permissions', 'Policy.ReadWrite.PermissionGrant');
  add('takeover', 'add a sign-in method to any account and sign in as that person', 'UserAuthenticationMethod.ReadWrite.All UserAuthMethod-TAP.ReadWrite.All UserAuthMethod-Phone.ReadWrite.All UserAuthMethod-QR.ReadWrite.All UserAuthMethod-HardwareOATH.ReadWrite.All');
  add('takeover', 'add a sign-in service it controls and sign in as anyone', 'Domain.ReadWrite.All');
  add('takeover', 'add anyone to groups that hold admin roles', 'PrivilegedAccess.ReadWrite.AzureADGroup PrivilegedAssignmentSchedule.ReadWrite.AzureADGroup PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup');
  add('takeover', 'change admin role assignments through an older interface', 'PrivilegedAccess.ReadWrite.AzureAD PrivilegedAccess.ReadWrite.AzureResources');
  add('takeover', 'change users, groups and most other directory data', 'Directory.ReadWrite.All');
  add('takeover', 'add anyone to groups, and so to the access that groups give', 'Group.ReadWrite.All GroupMember.ReadWrite.All');
  add('takeover', 'run scripts on managed devices, including those of administrators', 'DeviceManagementScripts.ReadWrite.All DeviceManagementConfiguration.ReadWrite.All');
  add('takeover', 'give anyone control of managed devices', 'DeviceManagementRBAC.ReadWrite.All');
  add('takeover', 'reset passwords', 'User-PasswordProfile.ReadWrite.All');
  add('takeover', 'sign in as the apps it owns and use their permissions', 'Application.ReadWrite.OwnedBy');
  add('takeover', 'change access packages so that they give access without approval', 'EntitlementManagement.ReadWrite.All');
  add('takeover', 'remove MFA and approval from activating admin roles', 'RoleManagementPolicy.ReadWrite.Directory RoleManagementPolicy.ReadWrite.AzureADGroup');
  add('takeover', 'add a trusted certificate and sign in as anyone, where certificate sign-in is on', 'Organization.ReadWrite.All');
  add('takeover', 'turn on weaker sign-in methods', 'Policy.ReadWrite.AuthenticationMethod');
  add('takeover', 'change user accounts, which can also put them into groups that fill by rule', 'User.ReadWrite.All SignInIdentifier.ReadWrite.All');
  add('takeover', 'lift the protection of restricted admin accounts', 'AdministrativeUnit.ReadWrite.All');
  add('takeover', 'change partner access to customer tenants', 'DelegatedAdminRelationship.ReadWrite.All');
  add('takeover', 'hand control of cloud groups to on-premises Active Directory', 'Group-OnPremisesSyncBehavior.ReadWrite.All');
  add('takeover', 'change how accounts are synced', 'Synchronization.ReadWrite.All');
  add('lockout', 'turn off Conditional Access, or block everyone with it', 'Policy.ReadWrite.ConditionalAccess');
  add('lockout', 'turn off every account', 'User.EnableDisableAccount.All');
  add('lockout', 'delete every account', 'User.DeleteRestore.All');
  add('lockout', 'mark every account as compromised, which can block sign-in', 'SecurityIdentitiesActions.ReadWrite.All');
  add('data', 'open and change every mailbox', 'full_access_as_app');
  add('data', 'read, change and delete mail in every mailbox', 'Mail.ReadWrite Mail-Advanced.ReadWrite.All');
  add('data', 'read, change and delete everything in every mailbox', 'MailboxItem.ReadWrite.All');
  add('data', 'export everything from every mailbox and import items into it', 'MailboxItem.ImportExport.All');
  add('data', 'control every SharePoint site and its files', 'Sites.FullControl.All');
  add('data', 'read, change and delete every file', 'Files.ReadWrite.All');
  add('data', 'read and change everything in every SharePoint site', 'Sites.ReadWrite.All Sites.Manage.All');
  add('data', 'read and change every Teams chat', 'Chat.ReadWrite.All');
  add('data', 'read and change every OneNote notebook', 'Notes.ReadWrite.All');
  add('data', 'change the settings and mail rules of every mailbox', 'MailboxSettings.ReadWrite');
  add('data', 'read and change every calendar', 'Calendars.ReadWrite');
  add('data', 'read and change the contacts in every mailbox', 'Contacts.ReadWrite');
  add('send', 'send mail as anyone', 'Mail.Send');
  add('read', 'read mail in every mailbox', 'Mail.Read');
  add('read', 'read everything in every mailbox', 'MailboxItem.Read.All');
  add('read', 'export everything from every mailbox', 'MailboxItem.Export.All');
  add('read', 'read every file', 'Files.Read.All');
  add('read', 'read everything in every SharePoint site', 'Sites.Read.All');
  add('read', 'read every Teams chat', 'Chat.Read.All ChatMessage.Read.All');
  add('read', 'read the messages in every Teams channel', 'ChannelMessage.Read.All');
  add('read', 'read the transcripts of every Teams meeting', 'OnlineMeetingTranscript.Read.All');
  add('read', 'open the recordings of every Teams meeting', 'OnlineMeetingRecording.Read.All');
  add('read', 'read what everyone asked Microsoft 365 Copilot, with the answers', 'AiEnterpriseInteraction.Read.All');
  add('read', 'read every OneNote notebook', 'Notes.Read.All');
  const text = v => String(v ?? '').trim();
  const split = v => text(v).split(';').map(text).filter(Boolean);
  const plural = (n, one, many = one + 's') => n.toLocaleString() + ' ' + (n === 1 ? one : many);
  const joined = parts => parts.length < 3 ? parts.join(' and ') : parts.slice(0, -1).join(', ') + ' and ' + parts.at(-1);
  // The inventory marks permissions of the older Exchange and SharePoint interfaces. They reach
  // mail and files too, but nothing in the directory: SharePoint's User.ReadWrite.All is about profiles.
  const older = / \((Exchange|SharePoint) Online\)$/;
  function read(name) {
    const hit = known.get(name.replace(older, '').toLowerCase());
    const {
      kind,
      effect = '',
      rank = known.size
    } = hit && !(older.test(name) && ['takeover', 'lockout'].includes(hit.kind)) ? hit : {
      kind: /ReadWrite|FullControl|\.(Manage|Write|Create|Delete|Send)\b/i.test(name) ? 'write' : 'other'
    };
    return {
      name,
      kind,
      effect,
      rank,
      level: kinds[kind].level
    };
  }
  const list = names => [].concat(names || []).map(read).sort((a, b) => order.indexOf(a.kind) - order.indexOf(b.kind) || a.rank - b.rank || (a.name < b.name ? -1 : 1));
  const groups = names => order.map(kind => ({
    kind,
    ...kinds[kind],
    items: list(names).filter(p => p.kind === kind)
  })).filter(g => g.items.length);
  const say = p => p.effect + ' (' + p.name + ')';

  // The strongest thing an app can do, and why. A role is held today. A permission is a way to get there.
  const cache = new WeakMap();
  function app(row) {
    if (cache.has(row)) return cache.get(row);
    const roles = split(row.DirectoryRoles),
      admin = roles.filter(role => !ReportReach.reader(role));
    const items = list(split(row.ApplicationPermissions)),
      top = items[0];
    // Without the names, the tier that the collector recorded still says how strong they are.
    const tier = {
      'tier 0': 'takeover',
      'tier 1': 'data',
      other: 'other',
      'delegated only': 'user',
      none: 'none'
    }[text(row.PermissionTier).toLowerCase()];
    const kind = admin.length ? 'role' : top?.kind || tier;
    const same = items.filter(p => p.kind === kind).length - 1;
    // A role is held today, and a permission may lead further than the role does, so both are said (#1410).
    const further = kind === 'role' && ['takeover', 'lockout'].includes(top?.kind) ? top : null;
    const why = !kind ? '' : kind === 'role' ? 'holds ' + joined(admin) + (further ? ', and can ' + say(further) : '') : top?.effect ? 'can ' + say(top) + (same ? ', and has ' + plural(same, 'more permission') + ' like it' : '') : kind === 'takeover' ? 'has an app permission that is a known way to take over a tenant' : kind === 'data' ? 'has an app permission that reaches everyone’s mail, chats or files' : roles.length ? 'holds only ' + joined(roles) : kind === 'user' ? 'acts only for people who signed in to it, within their own rights' : kind === 'none' ? 'has no permissions' : 'has no permission that this report knows as dangerous';
    const result = {
      kind: kind || '',
      ...(kinds[kind] || {
        level: 'info',
        label: ''
      }),
      why,
      roles,
      admin,
      high: ['role', 'takeover', 'lockout', 'data', 'send', 'read'].includes(kind),
      off: !!text(row.Enabled) && !ReportInventory.yes(row.Enabled)
    };
    cache.set(row, result);
    return result;
  }
  return {
    kinds,
    known,
    read,
    list,
    groups,
    say,
    app,
    split,
    plural
  };
})();

// A permission name breaks after a dot when it does not fit.
function PermissionName({
  name,
  level
}) {
  return /*#__PURE__*/React.createElement("code", {
    className: "perm",
    "data-level": level
  }, name.split(/(?<=\.)/).map((part, i) => /*#__PURE__*/React.createElement(React.Fragment, {
    key: i
  }, i > 0 && /*#__PURE__*/React.createElement("wbr", null), part)));
}

// Text that names permissions, with each dangerous one in the color of its level. The words around it say why.
function PermissionText({
  text
}) {
  return String(text ?? '').split(/([\w-]+(?:[._][\w-]+)+)/).map((part, i) => i % 2 && ReportPermissions.known.has(part.toLowerCase()) ? /*#__PURE__*/React.createElement(PermissionName, {
    key: i,
    name: part,
    level: ReportPermissions.read(part).level
  }) : part);
}
function PermissionLevel({
  level,
  children
}) {
  return /*#__PURE__*/React.createElement("strong", {
    className: "perm-level",
    "data-level": level
  }, children);
}

// Permissions of one level, each with what it allows. The rest are names only.
function PermissionGroup({
  level,
  label,
  items,
  children
}) {
  return /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement(PermissionLevel, {
    level: level
  }, label), items[0].effect ? /*#__PURE__*/React.createElement("ul", {
    className: "perm-effects"
  }, items.map(p => /*#__PURE__*/React.createElement("li", {
    key: p.name
  }, /*#__PURE__*/React.createElement(PermissionName, {
    name: p.name,
    level: level
  }), /*#__PURE__*/React.createElement("span", null, "Can ", p.effect)))) : /*#__PURE__*/React.createElement("ul", {
    className: "perm-names"
  }, items.map(p => /*#__PURE__*/React.createElement("li", {
    key: p.name
  }, /*#__PURE__*/React.createElement(PermissionName, {
    name: p.name
  })))), children);
}

// Everything an app may do, strongest first: roles, its own permissions, then what it does for people who sign in.
// The brief form folds away what is neither dangerous nor needed to understand the access.
function AppAccess({
  row,
  heading,
  brief
}) {
  const {
    admin,
    roles,
    off,
    kind,
    why
  } = ReportPermissions.app(row);
  const groups = ReportPermissions.groups(ReportPermissions.split(row.ApplicationPermissions));
  const told = groups.filter(g => g.items[0].effect),
    rest = groups.filter(g => !g.items[0].effect);
  const scopes = ReportPermissions.list(ReportPermissions.split(row.DelegatedPermissions));
  const strong = scopes.filter(p => ['takeover', 'lockout'].includes(p.kind));
  const users = Number(row.UserConsents) || 0;
  const {
    plural
  } = ReportPermissions;
  const people = plural(users, 'person', 'people');
  const names = /*#__PURE__*/React.createElement("ul", {
    className: "perm-names"
  }, scopes.map(p => /*#__PURE__*/React.createElement("li", {
    key: p.name
  }, /*#__PURE__*/React.createElement(PermissionName, {
    name: p.name,
    level: strong.includes(p) ? 'medium' : undefined
  }))));
  const more = rest.reduce((n, g) => n + g.items.length, 0);
  const others = rest.map(g => /*#__PURE__*/React.createElement(PermissionGroup, {
    key: g.kind,
    ...g
  }));
  const fold = (count, content) => brief ? /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, plural(count, 'other permission')), content) : content;
  return /*#__PURE__*/React.createElement("div", {
    className: "perm-access"
  }, heading && /*#__PURE__*/React.createElement("h3", null, heading), off && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, "Turned off."), " The app can’t sign in until someone turns it on again."), admin.length > 0 && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement(PermissionLevel, {
    level: "critical"
  }, ReportPermissions.kinds.role.label), /*#__PURE__*/React.createElement("p", null, "It holds ", admin.length === 1 ? 'this role' : 'these roles', " today: ", admin.join(', '), ".")), roles.length > admin.length && /*#__PURE__*/React.createElement("p", null, "Reader roles: ", roles.filter(role => !admin.includes(role)).join(', '), "."), told.map(g => /*#__PURE__*/React.createElement(PermissionGroup, {
    key: g.kind,
    ...g
  }, g.kind === 'takeover' && /*#__PURE__*/React.createElement("small", null, "These are known ways to gain control. Some also need a certain setting or group."))), told.some(g => g.items.some(p => /mail|calendar|contact|full_access/i.test(p.name))) && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("small", null, "Exchange can limit an app to some mailboxes. This report does not read that limit.")), !groups.length && !admin.length && why && kind !== 'user' && /*#__PURE__*/React.createElement("p", null, "It ", why, "."), more > 0 && fold(more, others), (scopes.length > 0 || users > 0) && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement(PermissionLevel, {
    level: strong.length ? 'medium' : 'info'
  }, ReportPermissions.kinds.user.label), /*#__PURE__*/React.createElement("p", null, "Only for people who signed in to it, and never beyond their own rights.", strong.length > 0 && /*#__PURE__*/React.createElement(React.Fragment, null, " If an administrator signs in, ", /*#__PURE__*/React.createElement(PermissionText, {
    text: strong.map(p => p.name).join(' and ')
  }), " ", strong.length === 1 ? 'lets' : 'let', " it change the tenant as that administrator."), ' ', scopes.length ? 'Allowed for everyone' + (users ? ', and ' + people + ' allowed more for themselves' : '') + (brief ? '.' : ':') : people + ' allowed it for themselves.'), scopes.length > 0 && (brief ? /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, plural(scopes.length, 'permission'), " for signed-in users"), names) : names)));
}

// The strongest access of an app with the reason under it, so that nobody has to open the record to understand it.
function AppHighest({
  row
}) {
  const {
    level,
    label,
    why,
    off
  } = ReportPermissions.app(row);
  if (!label) return /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—");
  return /*#__PURE__*/React.createElement("div", {
    className: "perm-cell"
  }, /*#__PURE__*/React.createElement(PermissionLevel, {
    level: off ? 'info' : level
  }, label), off && /*#__PURE__*/React.createElement("small", null, " turned off"), /*#__PURE__*/React.createElement("small", {
    className: "perm-why"
  }, /*#__PURE__*/React.createElement(PermissionText, {
    text: why.charAt(0).toUpperCase() + why.slice(1)
  }), "."));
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
  const decisionFields = ['checkId', 'setting', 'type', 'observedValue', 'approvedBy', 'evidence', 'justification', 'approvedAt', 'expiresAt', 'match', 'observedStatus'];
  const only = (input, fields) => input && typeof input === 'object' && !Array.isArray(input) && Object.keys(input).every(key => fields.includes(key));
  const guid = id => typeof id === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id);
  const action = row => ReportEvidence.caReview(row)?.label || kinds[row.status] || 'Review';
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
      schemaVersion: '1.1',
      tenantId: model.data.tenant?.[0]?.TenantId || '',
      decisions: []
    };
  }
  function validate(doc, model) {
    const tenant = model.data.tenant?.[0]?.TenantId || model.data.assessmentDecisions?.tenantId;
    if (!guid(tenant) || !guid(doc?.tenantId) || doc.tenantId.toLowerCase() !== tenant.toLowerCase()) throw new Error('A matching tenant ID is required. Regenerate with the Tenant section.');
    if (!only(doc, ['schemaVersion', 'tenantId', 'decisions']) || !ReportModel.decisionVersions.includes(doc.schemaVersion) || !Array.isArray(doc.decisions)) throw new Error('Invalid decision document.');
    const seen = new Set();
    for (const d of doc.decisions) {
      if (!only(d, decisionFields)) throw new Error('Invalid decision fields.');
      if (!/^[A-Z][A-Z0-9-]+$/.test(field(d.checkId)) || !['AcceptedRisk', 'ManualAttestation'].includes(d.type) || typeof d.observedValue !== 'string' || ![d.setting, d.approvedBy, d.justification, d.evidence].every(v => field(v).trim())) throw new Error('Provide the exact scope, observed value, approver, evidence and justification.');
      if (!(ReportModel.decisionTime(d.expiresAt) > ReportModel.decisionTime(d.approvedAt))) throw new Error('Provide valid dates. Expiry must follow approval.');
      if (!ReportModel.matchValid(d)) throw new Error('A risk accepted by result must be renewed within 12 months. Choose an earlier expiry.');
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
    if (decision.type === 'AcceptedRisk') {
      decision.match = form.match === 'SameResult' ? 'SameResult' : 'ExactValue';
      if (decision.match === 'SameResult') decision.observedStatus = row.status;
    }
    return validate({
      ...doc,
      schemaVersion: '1.1',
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
  const unsaved = !!work.dirty;
  useEffect(() => {
    if (!unsaved) return;
    const warn = e => {
      e.preventDefault();
      e.returnValue = '';
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [unsaved]);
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
    dirty: unsaved,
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
  const renewing = !!d?.daysLeft || d?.state === 'Expired';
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
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decision"), /*#__PURE__*/React.createElement("p", null, "Decisions can remove matching work from the open queue. The observation, verdict and scores remain unchanged."), d && /*#__PURE__*/React.createElement(DecisionNote, {
    row: row
  }), eligible ? /*#__PURE__*/React.createElement(React.Fragment, null, !(d?.type === 'AcceptedRisk' && d.observedValue !== String(row.current ?? '')) && /*#__PURE__*/React.createElement("p", null, "Observed value · ", String(row.current ?? '')), !decisionOpen ? /*#__PURE__*/React.createElement("button", {
    ref: decisionButton,
    className: "btn",
    onClick: () => setDecisionOpen(true)
  }, d?.state === 'EvidenceChanged' ? 'Review and approve again' : renewing ? 'Renew decision' : d ? 'Replace decision' : type) : /*#__PURE__*/React.createElement("form", {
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
  })), row.status !== 'Review' && /*#__PURE__*/React.createElement("fieldset", null, /*#__PURE__*/React.createElement("legend", null, "Keep this risk accepted while"), /*#__PURE__*/React.createElement("label", null, /*#__PURE__*/React.createElement("input", {
    type: "radio",
    name: "match",
    value: "ExactValue",
    defaultChecked: !ReportModel.byResult(d)
  }), /*#__PURE__*/React.createElement("span", null, "The value stays exactly the same", /*#__PURE__*/React.createElement("small", null, "Any change brings the finding back."))), /*#__PURE__*/React.createElement("label", null, /*#__PURE__*/React.createElement("input", {
    type: "radio",
    name: "match",
    value: "SameResult",
    defaultChecked: ReportModel.byResult(d)
  }), /*#__PURE__*/React.createElement("span", null, "The result does not get worse", /*#__PURE__*/React.createElement("small", null, "The value can change, for example when another account or domain is affected. Renew within 12 months.")))), /*#__PURE__*/React.createElement("label", null, "Approved at (UTC)", /*#__PURE__*/React.createElement("input", {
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
    defaultValue: renewing ? '' : planDate(d?.expiresAt)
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
  const lapsing = model.decisions.filter(d => d.daysLeft);
  return /*#__PURE__*/React.createElement("section", {
    className: "plan-form"
  }, /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("h2", null, "Assessor decisions (", model.decisions.length, ")"), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: download
  }, "Download decisions")), /*#__PURE__*/React.createElement("p", null, "Use this JSON file with ", /*#__PURE__*/React.createElement("code", null, "-AssessmentDecisionsPath"), " when regenerating the assessment. Only active matches affect open work."), error && /*#__PURE__*/React.createElement("p", {
    role: "alert"
  }, error), !!lapsing.length && /*#__PURE__*/React.createElement("p", {
    className: "ex-note",
    role: "note"
  }, lapsing.length === 1 ? '1 decision expires' : lapsing.length + ' decisions expire', " soon, the first in ", ReportModel.dayCount(Math.min(...lapsing.map(d => d.daysLeft))), ". Renew ", lapsing.length === 1 ? 'it' : 'them', " here, then download the file for the next assessment."), model.decisions.map((d, index) => {
    const matches = model.findings.filter(r => ReportPlan.key(r) === ReportPlan.key(d));
    return /*#__PURE__*/React.createElement("details", {
      className: "card",
      key: ReportPlan.key(d) + index
    }, /*#__PURE__*/React.createElement("summary", null, d.setting, " · ", ReportModel.decisionNames(d).join(' · ')), /*#__PURE__*/React.createElement("p", null, d.checkId, " · Approved by ", d.approvedBy, " on ", d.approvedAt, ". Expires ", d.expiresAt, "."), /*#__PURE__*/React.createElement("p", null, d.justification), /*#__PURE__*/React.createElement("p", null, "Evidence · ", d.evidence), /*#__PURE__*/React.createElement("p", null, "Original observation · ", d.observedValue), d.type === 'AcceptedRisk' && /*#__PURE__*/React.createElement("p", null, "Accepted while · ", ReportModel.decisionRule(d)), /*#__PURE__*/React.createElement("div", {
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

// Header and footer of every printed page. Browsers without margin boxes leave them out,
// so the same facts also stand at the start of the page.
function printMargins(model, {
  company = true
} = {}) {
  const {
    data
  } = model;
  const text = value => '"' + String(value).replace(/[^\w .,:·-]/gu, c => '\\' + c.codePointAt(0).toString(16) + ' ') + '"';
  const date = /^\d{4}-\d\d-\d\d/.exec(data.assessedAt || '')?.[0];
  const version = data.reportExtras?.run?.toolVersion;
  // The page names the product only when the report is not white label.
  const product = globalThis.document?.querySelector('link[data-brand]')?.dataset.brand;
  const tool = [product, version && 'v' + version].filter(Boolean).join(' ');
  const boxes = {
    'top-left': [company && data.tenant?.[0]?.OrgDisplayName, 'Microsoft 365 security assessment'].filter(Boolean).join(' · '),
    'top-right': date && 'Assessed ' + date,
    'bottom-left': tool
  };
  return '@page {margin:16mm 13mm;' + Object.entries(boxes).filter(([, value]) => value).map(([box, value]) => '@' + box + '{content:' + text(value) + ';font:8pt "Segoe UI",system-ui,sans-serif;color:#394b61}').join('') + '@bottom-right{content:"Page " counter(page) " of " counter(pages);font:8pt "Segoe UI",system-ui,sans-serif;color:#394b61}}';
}

// Render a fresh print document, so page limits, collapsed sections, dialog
// visibility and the working screen never determine the printed population.
// Open checks print in full, in the order to fix them. Everything else is a table row
// and framework codes stay out unless asked for: printing both in full for every check
// turned 111 checks into 455 pages.
function technicalReport(doc, {
  model,
  plan = {},
  overrides
}, items, {
  full = false,
  everyCheck = false,
  mappings = false
} = {}) {
  const el = (parent, tag, value, className) => {
    const node = doc.createElement(tag);
    if (value != null) node.textContent = String(value);
    if (className) node.className = className;
    parent.append(node);
    return node;
  };
  doc.title = full ? 'Security assessment findings' : 'Selected assessment findings';
  el(doc.head, 'style', [printMargins(model), 'body{font:9.5pt/1.45 "Segoe UI",system-ui,sans-serif;overflow-wrap:anywhere;color:#162638;margin:0}', 'article{border-top:1px solid #aab3be;margin:0 0 .9rem;padding-top:.6rem} h1,h2,h3,h4,article>small{break-after:avoid}', 'h1{font-size:19pt;line-height:1.15;margin:0 0 .3rem} h2{font-size:13.5pt;margin:1.5rem 0 .5rem} h3{font-size:11pt;margin:0}', 'h4{font-size:9.5pt;margin:.6rem 0 0} p{margin:.3rem 0;white-space:pre-wrap}', 'table{border-collapse:collapse;width:100%;table-layout:fixed;margin:.4rem 0} thead{display:table-header-group}', 'th,td{border:1px solid #bac8d1;text-align:left;vertical-align:top;padding:.25rem .4rem;white-space:pre-wrap} th{background:#eef3f5}', 'tr{break-inside:avoid} .long tr{break-inside:auto} small{color:#394b61} .totals{font-size:11pt} .fail{color:#a12d22} .warning{color:#80480a} .review{color:#5d35a0}'].join(''));
  const addTable = (parent, titles, rows, {
    widths = [],
    className
  } = {}) => {
    const table = el(parent, 'table', null, className),
      head = el(el(table, 'thead'), 'tr'),
      body = el(table, 'tbody');
    titles.forEach((title, i) => {
      const th = el(head, 'th', title);
      if (widths[i]) th.style.width = widths[i];
    });
    for (const values of rows) {
      const tr = el(body, 'tr');
      for (const value of values) el(tr, 'td', value ?? '—');
    }
  };
  const {
    body
  } = doc;
  const names = new Map((model.data.frameworks || []).map(def => [def.frameworkId || def.id, def.label || def.full]));
  const severities = ['critical', 'high', 'medium', 'low'];
  const rank = row => severities.includes(row.severity) ? severities.indexOf(row.severity) : severities.length;
  const rows = items.map(item => item.row);
  const needsWork = rows.filter(row => ['Fail', 'Warning', 'Review'].includes(row.status)).sort((a, b) => rank(a) - rank(b));
  const open = needsWork.filter(row => row.actionable && !row.otherFrameworksOnly),
    decided = needsWork.filter(row => !row.actionable);
  const rest = rows.filter(row => !needsWork.includes(row));
  el(body, 'h1', doc.title);
  el(body, 'p', [model.data.tenant?.[0]?.OrgDisplayName, model.data.assessedAt || 'Date unavailable'].filter(Boolean).join(' · '));
  if (model.data.reportExtras?.run?.quickScan) el(body, 'p', 'Quick Scan · Critical and high severity only.');
  if (model.collection.sections.label) el(body, 'p', model.collection.sections.label + '.');
  const order = ['Fail', 'Warning', 'Review', 'Pass', 'Info'].concat(ReportModel.unassessedOutcomes);
  const counts = new Map();
  for (const row of [...needsWork, ...rest].sort((a, b) => order.indexOf(a.status) - order.indexOf(b.status))) {
    const label = ReportModel.resultLabel(row);
    counts.set(label, (counts.get(label) || 0) + 1);
  }
  el(body, 'p', [...counts].map(([label, n]) => n + ' ' + label).join(' · '), 'totals');
  el(body, 'p', (full ? items.length + ' checks' : items.length + ' selected findings of ' + model.findings.length + ' collected') + '. Coverage ' + model.collection.state + '.');
  const hidden = model.findings.filter(row => row.hidden).length;
  if (hidden) el(body, 'p', hidden + ' hidden findings omitted. Counts still reflect collected results.');
  el(body, 'small', 'Private technical detail. Includes observation values and evidence.');
  function detail(row) {
    const a = el(body, 'article');
    el(a, 'h3', row.setting || row.checkId);
    const line = el(a, 'small');
    el(line, 'b', ReportModel.resultLabel(row), String(row.status).toLowerCase());
    line.append(' · ' + [row.severity, row.checkId, row.section, row.domain, ReportModel.decisionLabel(row.decision)].filter(Boolean).join(' · '));
    const {
      observed,
      expected,
      fields,
      raw,
      grants
    } = ReportEvidence.details(row);
    const text = value => ReportEvidence.text(value) || 'Empty value';
    if (grants) {
      el(a, 'h4', 'Observed');
      addTable(a, ['Reported application', 'Permission'], grants.apps.flatMap(g => g.entries.map(token => [g.names[0], token])));
      if (expected != null) {
        el(a, 'h4', 'Expected');
        el(a, 'p', text(expected));
      }
    } else if (observed != null || expected != null) {
      addTable(a, ['Observed', 'Expected'], [[observed == null ? null : text(observed), expected == null ? null : text(expected)]], {
        className: 'long'
      });
    }
    for (const [key, value] of [['Impact', row.impact], ['Rationale', row.rationale], ['How to fix', row.remediation]]) {
      if (value == null) continue;
      el(a, 'h4', key);
      el(a, 'p', text(value));
    }
    const signed = row.decision;
    if (signed) {
      el(a, 'h4', 'Assessor decision');
      el(a, 'p', [ReportModel.decisionNames(signed).join(' · '), signed.justification, 'Evidence: ' + (signed.evidence || '—'), signed.type === 'AcceptedRisk' && 'Accepted while: ' + ReportModel.decisionRule(signed), 'Approved by ' + signed.approvedBy + ' on ' + signed.approvedAt + '. Expires ' + signed.expiresAt + '.'].filter(Boolean).join('\n'));
    }
    const links = (row.references || []).map(ref => ref.url).filter(url => /^https:\/\//i.test(url));
    if (links.length) el(a, 'p', links.join('\n'));
    if (raw != null) {
      el(a, 'h4', 'Raw evidence');
      el(a, 'p', text(raw));
    }
    const source = [...fields.map(([key, value]) => key + ': ' + ReportEvidence.text(value)), row.sourceRef && row.sourceRef.fileName + ' record ' + row.sourceRef.ordinal].filter(Boolean);
    if (source.length) el(a, 'small', source.join(' · '));
    const controls = mappings ? Object.entries(row.fwMeta || {}) : [];
    if (controls.length) {
      el(a, 'h4', 'Framework controls');
      for (const [id, meta] of controls) {
        const profiles = [meta?.profiles].flat().filter(Boolean).join(', ');
        el(a, 'p', (names.get(id) || id) + ': ' + [meta?.controlId].flat().join(', ').replaceAll(';', ', ') + (profiles && ' (' + profiles + ')'));
      }
    }
  }
  const planned = open.filter(row => ReportBriefing.laneVisible(overrides, row.effectiveLane));
  const omitted = open.length - planned.length;
  const lanes = ['now', 'soon', 'later'].map(id => [id, open.filter(row => row.effectiveLane === id)]).filter(([, list]) => list.length);
  if (planned.length) {
    el(body, 'h2', 'Action plan');
    addTable(body, ['Timing', 'Severity', 'Finding', 'Check', 'Owner', 'Ticket'], lanes.flatMap(([id, list]) => list.filter(row => planned.includes(row)).map(row => [ReportExplore.lanes[id], row.severity, row.setting, row.checkId, plan[row.instanceId]?.owner, plan[row.instanceId]?.ticket])), {
      widths: ['10%', '11%', '33%', '22%', '13%', '11%']
    });
  }
  if (omitted) el(body, 'p', omitted + (omitted === 1 ? ' open check' : ' open checks') + ' omitted from the action plan due to hidden lanes.');
  const section = (title, list) => {
    if (!list.length) return;
    el(body, 'h2', title + ' · ' + list.length);
    for (const row of list) detail(row);
  };
  for (const [id, list] of lanes) section('Open checks · ' + ReportExplore.lanes[id], list);
  section('Open checks for other frameworks', needsWork.filter(row => row.actionable && row.otherFrameworksOnly));
  section('Checks with a recorded decision', decided);
  if (everyCheck) section('Passed and other checks', rest);else if (rest.length) {
    el(body, 'h2', 'Passed and other checks · ' + rest.length);
    addTable(body, ['Result', 'Finding', 'Check', 'Observed'], rest.map(row => [ReportModel.resultLabel(row), row.setting, row.checkId, ReportEvidence.text(ReportEvidence.details(row).observed ?? '—')]), {
      widths: ['12%', '32%', '22%', '34%'],
      className: 'long'
    });
  }
  if (full && model.indicators.length) section('Investigation results', model.indicators.filter(row => !row.hidden));
  if (full) {
    el(body, 'h2', 'Collection');
    addTable(body, ['Section', 'Collector', 'Status', 'Details'], model.collection.collectors.map(c => [c.Section, c.Collector, c.Status, c.Error]));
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
      const text = v => Number.isFinite(v.yes) && Number.isFinite(v.known) ? v.yes + ' of ' + v.known + (v.unknown ? ' · ' + v.unknown + ' unknown' : '') : ReportEvidence.text(v);
      addTable(body, ['Field', 'Value'], rows.map(([k, v]) => [k, text(v)]));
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

// Print a separate document from a hidden frame. Browsers suggest the page title as the
// PDF file name, so lend it the export's name while the print window opens.
function printDocument(name, fill, notify) {
  const frame = document.createElement('iframe');
  frame.setAttribute('title', 'Print preview');
  frame.dataset.transient = 'true';
  frame.style.cssText = 'position:fixed;width:1px;height:1px;left:-20px;top:0;border:none';
  document.body.append(frame);
  const title = document.title;
  try {
    const view = frame.contentWindow;
    fill(view.document);
    view.addEventListener('afterprint', () => setTimeout(() => frame.remove(), 0), {
      once: true
    });
    document.title = name;
    view.print();
  } catch {
    frame.remove();
    notify('Printing is unavailable in this browser.');
  } finally {
    document.title = title;
  }
}

// What one account can reach: roles, other people's mailboxes, groups, teams,
// devices and mail it sends outside. Each fact comes from a source file of this
// run. A file that is missing leaves its part out and is named, so a short list
// is never mistaken for little access.
const ReportReach = (() => {
  const lower = v => ReportAssessment.text(v).trim().toLowerCase();
  const address = v => lower(v).replace(/^smtp:/, '');
  const domain = v => address(v).split('@')[1] || '';
  const read = (model, file) => ReportInventory.records(model, ReportInventory.source(model, file)).rows || null;
  function json(value) {
    for (let i = 0; i < 2 && typeof value === 'string'; i++) {
      try {
        value = JSON.parse(value);
      } catch {
        return null;
      }
    }
    return value && typeof value === 'object' ? value : null;
  }
  const add = (map, key, item) => {
    if (!key) return;
    if (!map.has(key)) map.set(key, []);
    map.get(key).push(item);
  };

  // Exchange names a delegate by sign-in name, address, object ID or display name.
  // A display name counts only when one account or group uses it.
  function directory(model) {
    const users = read(model, '27-User-Inventory.csv') || [];
    const groups = read(model, '29-Group-Inventory.csv') || [];
    const exact = new Map(),
      named = new Map();
    const byId = new Map();
    for (const row of users) {
      const found = {
        kind: 'user',
        key: lower(row.UserPrincipalName),
        row,
        name: row.DisplayName || row.UserPrincipalName
      };
      for (const key of [lower(row.UserPrincipalName), lower(row.ObjectId)]) if (key) exact.set(key, found);
      byId.set(found.key, found);
      add(named, lower(row.DisplayName), found);
    }
    for (const row of groups) {
      const found = {
        kind: 'group',
        key: 'group:' + address(row.PrimarySmtpAddress),
        row,
        name: row.DisplayName || row.PrimarySmtpAddress
      };
      if (row.PrimarySmtpAddress && !exact.has(address(row.PrimarySmtpAddress))) exact.set(address(row.PrimarySmtpAddress), found);
      add(named, lower(row.DisplayName), found);
    }
    for (const row of read(model, '28-Mailbox-Inventory.csv') || []) {
      const owner = exact.get(lower(row.ObjectId)) || byId.get(lower(row.UserPrincipalName));
      if (owner && row.PrimarySmtpAddress) exact.set(address(row.PrimarySmtpAddress), owner);
    }
    return value => {
      const key = address(value);
      // Exchange shows a bare security ID when the account behind it was deleted.
      if (/^s-1-5-21-/.test(key)) return {
        kind: 'deleted',
        key,
        name: ReportAssessment.text(value)
      };
      const matches = named.get(key) || [];
      return exact.get(key) || (matches.length === 1 ? matches[0] : {
        kind: 'unknown',
        key,
        name: ReportAssessment.text(value)
      });
    };
  }

  // A reader role looks and changes nothing, so it does not administer the tenant.
  const reader = role => /\breaders?$/i.test(ReportAssessment.text(role).trim());
  const highest = ['Global', 'Privileged Role', 'Privileged Authentication', 'Security', 'Conditional Access', 'Application', 'Cloud Application', 'Hybrid Identity', 'Exchange', 'SharePoint', 'Intune', 'User', 'Authentication', 'Helpdesk'].map(name => name + ' Administrator');
  // The directory roles of an account, the most powerful first. An eligible role has to be activated before it works.
  function roles(model) {
    const all = new Map();
    for (const r of read(model, '04-Admin-Roles.csv') || []) for (const key of new Set([lower(r.MemberUPN), lower(r.MemberId)])) if (r.RoleName) add(all, key, r);
    const rank = role => reader(role) ? 99 : highest.indexOf(role) < 0 ? 50 : highest.indexOf(role);
    const order = names => [...new Set(names)].sort((a, b) => rank(a) - rank(b) || ReportInventory.collator.compare(a, b));
    return row => {
      const held = all.get(lower(row.UserPrincipalName)) || all.get(lower(row.ObjectId)) || [];
      const later = r => /^eligible$/i.test(r.AssignmentType || '');
      const active = order(held.filter(r => !later(r)).map(r => r.RoleName));
      const eligible = order(held.filter(later).map(r => r.RoleName)).filter(role => !active.includes(role));
      return {
        names: [...active, ...eligible.map(role => role + ' (eligible)')],
        admin: active.find(role => !reader(role)) || '',
        eligible: eligible.some(role => !reader(role))
      };
    };
  }

  // A collector that found nothing writes no file. The run record tells that apart from one that did not run.
  const empty = (model, collector) => model.collection.collectors.some(c => c?.Collector === collector && c.Status === 'Complete' && !c.Error && Number(c.Items) === 0);

  // Who can open or send from someone else's mailbox, one entry per delegate.
  function delegates(model) {
    const rows = read(model, '11c-Mailbox-Permissions.csv');
    if (!rows) return null;
    const find = directory(model);
    const all = new Map();
    for (const row of rows) {
      if (!row.GrantedTo) continue;
      const who = find(row.GrantedTo),
        box = address(row.MailboxAddress) || lower(row.Mailbox);
      if (who.kind === 'user' && find(box).key === who.key) continue;
      const item = all.get(who.key) || {
        ...who,
        principal: who.row || null,
        rows: [],
        opens: new Map(),
        sends: new Map()
      };
      item.rows.push(row);
      if (/^fullaccess$/i.test(row.PermissionType)) item.opens.set(box, row);else item.sends.set(box, row);
      item.sendAs = item.sendAs || /^sendas$/i.test(row.PermissionType);
      all.set(who.key, item);
    }
    return [...all.values()].sort((a, b) => b.opens.size - a.opens.size || ReportInventory.collator.compare(a.name, b.name));
  }

  // The tenant's own mail domains. Without the tenant file, mailbox addresses stand in.
  function ownDomains(model) {
    const own = new Set(ReportAssessment.text(read(model, '01-Tenant-Info.csv')?.[0]?.VerifiedDomains).split(/[;,]/).map(lower).filter(Boolean));
    if (!own.size) for (const row of read(model, '28-Mailbox-Inventory.csv') || []) if (domain(row.PrimarySmtpAddress)) own.add(domain(row.PrimarySmtpAddress));
    return own;
  }

  // Every automatic forward to an outside address that this run saw switched on.
  // Several collectors can see the same one, so each is kept once.
  function forwards(model) {
    const own = ownDomains(model),
      found = new Map();
    const personal = new Set();
    // What Exchange delivered to each address. The activity report knows only rules set lately; the compromise checks trace the rest.
    const activity = read(model, '11d-Outside-Activity.csv') || [];
    const traced = new Map(activity.filter(r => r.RecordType === 'Forward').map(r => [address(r.OutsideParty), r]));
    const note = (kind, account, rule, to, extra) => {
      const target = address(to);
      if (!target || own.has(domain(target))) return;
      const key = [kind, kind === 'flow' ? '' : lower(account), lower(rule), target].join('|');
      found.set(key, {
        ...found.get(key),
        kind,
        account: ReportAssessment.text(account),
        rule,
        to: target,
        ...extra
      });
    };
    const check = id => model.findings.find(row => ptBaseId(row.checkId) === id);
    const boxes = read(model, '28-Mailbox-Inventory.csv');
    for (const row of boxes || []) if (domain(row.ForwardingSmtpAddress)) note('mailbox', row.UserPrincipalName || row.PrimarySmtpAddress, '', row.ForwardingSmtpAddress, {
      box: row
    });
    const saved = check('EXO-PERSONALMAIL-001');
    for (const item of [].concat(json(saved?.evidence?.raw)?.Forwards || []).filter(Boolean)) {
      personal.add(address(item.Address));
      if (/rule/i.test(item.Kind)) note('flow', '', item.Name, item.Address, {
        finding: saved
      });else note('mailbox', item.Name, '', item.Address, {
        finding: saved
      });
    }
    const events = id => {
      const row = (model.indicators || []).find(r => ptBaseId(r.checkId) === id);
      return [row, [].concat(json(row?.evidence?.raw)?.events || []).filter(Boolean)];
    };
    const [rules, list] = events('IOC-INBOXRULE-001');
    for (const event of list) {
      for (const row of [].concat(event.Deliveries || []).filter(Boolean)) if (!traced.has(address(row.Address))) traced.set(address(row.Address), row);
      // Reports made before the destination was saved name the addresses only in the sentence.
      const targets = event.Addresses != null ? ReportAssessment.text(event.Addresses).split(/;\s*/) : ReportAssessment.text(event.Detail).match(/[^\s,;:]+@[^\s,;]+\w/g) || [];
      if (/\(disabled\)/.test(event.Detail)) continue;
      for (const to of targets) note('rule', event.Actor, ReportAssessment.text(event.Target) || '(no name)', to, {
        finding: rules
      });
      if (/^personal mail$/i.test(event.Destination) && targets.length === 1) personal.add(address(targets[0]));
    }
    for (const row of activity) if (/^personal mail$/i.test(row.PartyType)) personal.add(address(row.OutsideParty));
    return {
      list: [...found.values()],
      traced,
      isPersonal: to => personal.has(address(to)),
      rulesRead: !!rules && ['Pass', 'Warning', 'Fail'].includes(rules.status)
    };
  }

  // One entry per account with everything it reaches. Used by the account list and its detail.
  function build(model) {
    const mailboxes = delegates(model),
      mail = forwards(model);
    const find = directory(model);
    const groups = read(model, '29-Group-Inventory.csv'),
      teams = read(model, '30-Teams-Inventory.csv');
    const opens = new Map((mailboxes || []).map(item => [item.key, item]));
    const sent = new Map(),
      owned = new Map(),
      led = new Map();
    for (const item of mail.list) if (item.account) add(sent, find(item.account).key, {
      ...item,
      personal: mail.isPersonal(item.to)
    });
    const names = value => ReportAssessment.text(value).split(/[;,]/).map(s => s.trim()).filter(Boolean);
    for (const row of groups || []) for (const name of names(row.ManagedBy)) add(owned, find(name).key, row);
    for (const row of teams || []) for (const name of names(row.Owners)) add(led, find(name).key, row);
    const exposed = ReportExposures.build(model).find(item => item.id === 'password-only');
    const bare = new Set((exposed?.who || []).filter(w => w.records?.tab === 'users').flatMap(w => w.records.ordinals));
    const missing = [['mailbox access (Email)', mailboxes, 'Mailbox Permissions'], ['groups (Inventory)', groups, 'Group Inventory'], ['Teams (Inventory)', teams, 'Teams Inventory']].filter(([, rows, collector]) => !rows && !empty(model, collector)).map(([label]) => label);
    return row => {
      const key = lower(row.UserPrincipalName);
      return {
        access: opens.get(key) || null,
        forwards: sent.get(key) || [],
        groups: owned.get(key) || [],
        teams: led.get(key) || [],
        synced: /^synced$/i.test(row.Source),
        passwordOnly: bare.has(row.$ordinal),
        missing
      };
    };
  }
  return {
    build,
    delegates,
    forwards,
    ownDomains,
    directory,
    roles,
    reader,
    empty,
    json,
    address,
    domain
  };
})();
function searchIndex(model) {
  const pages = Object.entries(reportSections(model).pages).map(([view, label]) => ({
    view,
    label,
    text: label.toLowerCase()
  }));
  const results = [...model.findings, ...model.indicators].filter(row => !row.hidden).map(row => ({
    row,
    label: row.setting || row.checkId,
    text: [row.checkId, row.setting, row.status, ReportModel.resultLabel(row), row.domain, row.current, row.recommended, row.severity, row.remediation, (row.frameworks || []).join(' '), ...Object.values(row.fwMeta || {}).map(meta => meta?.controlId)].join(' ').toLowerCase()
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
  }, /*#__PURE__*/React.createElement("strong", null, result.label), /*#__PURE__*/React.createElement("span", null, result.view ? 'Report view' : [result.row.checkId, result.row.domain, ReportModel.resultLabel(result.row)].filter(Boolean).join(' · '))))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Use ↑ and ↓ to move between results and Enter to open."));
}

// Microsoft's Secure Score items for places that no check here covers: on-premises Active
// Directory and devices (#1457). They are Microsoft's measurement, so they stay out of the
// findings, the pass rates and the action plan. For the settings that both measure, the
// finding shows Microsoft's answer next to ours (#1458). It never changes a result.
const ReportSecureScore = (() => {
  const areas = [{
    id: 'Active Directory',
    icon: 'building',
    from: 'Defender for Identity'
  }, {
    id: 'Devices',
    label: 'Device',
    icon: 'browser',
    from: 'Defender for Endpoint'
  }];
  const known = value => typeof value === 'number' && Number.isFinite(value);
  // Floating point noise: 4.999999 of 5 is full.
  const left = item => known(item.maxPoints) && known(item.points) ? Math.max(0, Math.round((item.maxPoints - item.points) * 100) / 100) : null;
  const number = value => known(value) ? String(Math.round(value * 100) / 100) : 'Unknown';
  function read(model) {
    const items = Array.isArray(model.data.secureScoreItems) ? model.data.secureScoreItems.filter(item => item?.title) : [];
    const found = areas.map(area => {
      const own = items.filter(item => item.area === area.id);
      const open = own.filter(item => left(item) !== 0).sort((a, b) => (left(b) ?? -1) - (left(a) ?? -1) || (b.exposedDevices ?? 0) - (a.exposedDevices ?? 0) || a.title.localeCompare(b.title));
      return {
        ...area,
        items: own,
        open,
        full: own.filter(item => left(item) === 0).sort((a, b) => a.title.localeCompare(b.title))
      };
    }).filter(area => area.items.length);
    return found.length ? found : null;
  }
  // The address comes from Microsoft's data. Only its own admin sites become a link.
  const link = url => /^https:\/\/([a-z0-9-]+\.)+(microsoft|azure|office|office365|microsoftonline)\.(com|us)([/?#]|$)/i.test(url || '') ? url : null;
  const answer = row => row.microsoft?.title ? row.microsoft : null;
  const differences = model => model.findings.filter(row => answer(row)?.agreement === 'differs');
  // 'Mailbox auditing is on · 3 of 3 points'. Microsoft's own words can be missing.
  const said = ({
    status,
    points,
    maxPoints,
    answer
  }) => [status, answer === 'unknown' ? 'no points, because Microsoft did not measure it' : number(points) + ' of ' + number(maxPoints) + ' points'].filter(Boolean).join(' · ');
  return {
    read,
    left,
    number,
    link,
    answer,
    differences,
    said
  };
})();

// Shown in a finding when Microsoft's answer adds something: it differs, or the check needs a person.
function MicrosoftAnswer({
  row
}) {
  const found = ReportSecureScore.answer(row);
  if (!found) return null;
  const {
      agreement,
      title,
      reason
    } = found,
    url = ReportSecureScore.link(found.url);
  const known = agreement === 'known' && reason;
  if (agreement !== 'differs' && !known && row.status !== 'Review') return null;
  return /*#__PURE__*/React.createElement("section", {
    className: "ex-note"
  }, /*#__PURE__*/React.createElement("h3", null, agreement === 'differs' ? 'Microsoft gives a different answer' : known ? 'Why Microsoft gives a different answer' : 'What Microsoft says'), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("strong", null, title), /*#__PURE__*/React.createElement("br", null), ReportSecureScore.said(found)), /*#__PURE__*/React.createElement("p", null, known ? reason : agreement === 'differs' ? 'One of the two is wrong or measures something else. Check the setting before you act.' : 'Use it as a hint. It does not decide this check.', " Microsoft can be days behind after a change."), url && /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("a", {
    href: url,
    target: "_blank",
    rel: "noreferrer"
  }, "Open the Secure Score item ↗")));
}
function SecureScoreTable({
  title,
  rows,
  devices,
  open
}) {
  const {
    left,
    number,
    link
  } = ReportSecureScore;
  const text = {
    title: item => item.title,
    left: item => number(left(item)),
    points: item => number(item.points) + ' of ' + number(item.maxPoints),
    seen: item => devices ? item.exposedDevices == null ? '' : item.exposedDevices + ' of ' + item.devices : item.status,
    userImpact: item => item.userImpact
  };
  const records = rows.map(item => ({
    ...Object.fromEntries(Object.entries(text).map(([key, value]) => [key, value(item)])),
    id: item.id,
    url: link(item.url)
  }));
  return /*#__PURE__*/React.createElement(TenantInventory, {
    title: title,
    rows: records,
    open: open,
    columns: {
      title: 'Item',
      ...(open && {
        left: 'Points to gain'
      }),
      points: 'Points now',
      seen: devices ? 'Exposed devices' : 'What Microsoft saw',
      userImpact: 'User impact'
    },
    cell: (row, key) => key === 'title' && row.url ? /*#__PURE__*/React.createElement("a", {
      href: row.url,
      target: "_blank",
      rel: "noreferrer"
    }, row.title) : undefined
  });
}
function SecureScoreDifferences({
  rows,
  openFinding
}) {
  if (!rows.length) return null;
  const ids = rows.map(row => row.instanceId);
  const records = rows.map(row => ({
    id: row.instanceId,
    setting: row.setting || row.checkId,
    ours: ReportModel.resultLabel(row),
    microsoft: ReportSecureScore.said(row.microsoft),
    item: row.microsoft.title
  }));
  return /*#__PURE__*/React.createElement("section", {
    "aria-label": "Different answers"
  }, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "choice",
    size: 20
  }), " Different answers"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "For these settings, Secure Score and this assessment disagree. One of the two is wrong or measures something else, so check the setting before you act. Microsoft can be days behind after a change."), /*#__PURE__*/React.createElement(TenantInventory, {
    title: "Settings with different answers",
    rows: records,
    open: true,
    columns: {
      setting: 'Finding',
      ours: 'This assessment',
      microsoft: 'Microsoft',
      item: 'Secure Score item'
    },
    cell: (row, key) => key === 'setting' ? /*#__PURE__*/React.createElement("button", {
      className: "shell-link",
      onClick: () => openFinding(row.id, 'finding', ids)
    }, row.setting) : undefined
  }));
}
function SecureScorePage({
  model,
  navigate,
  openFinding
}) {
  const areas = ReportSecureScore.read(model) || [],
    differences = ReportSecureScore.differences(model);
  return /*#__PURE__*/React.createElement("section", {
    className: "assess",
    "aria-label": "Secure Score"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h1", null, "Secure Score"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "What Microsoft measures on your devices and in on-premises Active Directory. This assessment did not check these items itself, so they don't count in ", /*#__PURE__*/React.createElement("b", null, "Findings"), ", the pass rates or the action plan. ", /*#__PURE__*/React.createElement("b", null, "Findings"), " covers the cloud settings and shows Microsoft's answer in the evidence. Here you only see the ones where the two disagree."), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "0 points can also mean that an item does not apply to you, and Microsoft updates the score up to a day late. Open an item in the Defender portal before you act on it."), model.data.score?.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('briefing', {
      brief: 'scores'
    })
  }, "See the total Secure Score ", /*#__PURE__*/React.createElement(ShellIcon, {
    name: "forward",
    size: 15
  }))), /*#__PURE__*/React.createElement(SecureScoreDifferences, {
    rows: differences,
    openFinding: openFinding
  }), areas.map(({
    id,
    label = id,
    icon,
    from,
    items,
    open,
    full
  }) => /*#__PURE__*/React.createElement("section", {
    key: id,
    "aria-label": id
  }, /*#__PURE__*/React.createElement("h2", null, /*#__PURE__*/React.createElement(ShellIcon, {
    name: icon,
    size: 20
  }), " ", id), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, full.length, " of ", items.length, " ", items.length === 1 ? 'item has' : 'items have', " full points. Source: ", from, "."), open.length > 0 && /*#__PURE__*/React.createElement(SecureScoreTable, {
    title: label + ' items with points to gain',
    rows: open,
    devices: id === 'Devices',
    open: true
  }), full.length > 0 && /*#__PURE__*/React.createElement(SecureScoreTable, {
    title: label + ' items with full points',
    rows: full,
    devices: id === 'Devices'
  }))));
}
reportViews['secure-score'] = SecureScorePage;

// Checks that could not be read, grouped by what they wait on (#1465). The run finds
// the setup step for each check from its recorded reason. Checks without a known step
// are grouped here when they recorded the same reason. A group never changes a result.
const ReportSetup = (() => {
  function groups(model, rows) {
    const extras = model.data.reportExtras;
    const steps = new Map((Array.isArray(extras?.setupSteps) ? extras.setupSteps : []).filter(Boolean).map(step => [step.id, step]));
    const unread = rows.filter(row => row.status === 'Unknown');
    const byStep = new Map(),
      byReason = new Map(),
      single = [];
    const add = (map, key, row) => map.set(key, [...(map.get(key) || []), row]);
    for (const row of unread) {
      if (steps.has(row.setupStep)) add(byStep, row.setupStep, row);else {
        const reason = String(row.evidence?.limitations || '').trim();
        if (reason) add(byReason, ReportEvidence.notCollected(row)?.full || reason, row);else single.push(row);
      }
    }
    const largest = (a, b) => b.rows.length - a.rows.length;
    const shared = [...byReason].filter(([, list]) => list.length > 1).map(([reason, list]) => ({
      reason,
      rows: list
    })).sort(largest);
    return {
      steps: [...byStep].map(([id, list]) => ({
        step: steps.get(id),
        rows: list
      })).sort(largest),
      shared,
      other: [...single, ...[...byReason.values()].filter(list => list.length === 1).flat()],
      total: unread.length
    };
  }
  return {
    groups
  };
})();
function SetupSteps({
  model,
  rows,
  navigate,
  copyText,
  open = false
}) {
  const {
    steps,
    shared,
    other,
    total
  } = React.useMemo(() => ReportSetup.groups(model, rows), [model, rows]);
  if (!steps.length && !shared.length) return null;
  const waiting = steps.reduce((n, group) => n + group.rows.length, 0);
  const checks = n => ReportAssessment.count(n, 'check');
  const show = (list, title) => /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => ReportAssessment.explore(navigate, list, title)
  }, "View ", list.length === 1 ? 'the check' : 'the ' + checks(list.length), /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, ": ", title));
  return /*#__PURE__*/React.createElement("details", {
    className: "card setup-steps",
    open: open
  }, /*#__PURE__*/React.createElement("summary", null, /*#__PURE__*/React.createElement("strong", null, waiting ? checks(waiting) + (waiting === 1 ? ' waits on ' : ' wait on ') + (steps.length === 1 ? 'one step' : steps.length + ' steps') : checks(total) + ' could not be read'), /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, waiting ? 'They have no result yet. Each step gives them one.' : 'Some have the same cause.')), /*#__PURE__*/React.createElement("ul", null, steps.map(({
    step,
    rows: list
  }) => /*#__PURE__*/React.createElement("li", {
    key: step.id
  }, /*#__PURE__*/React.createElement("h3", null, step.title, " ", /*#__PURE__*/React.createElement("small", null, checks(list.length))), /*#__PURE__*/React.createElement("p", null, step.action), /*#__PURE__*/React.createElement("p", {
    className: "setup-command"
  }, /*#__PURE__*/React.createElement("code", null, step.command), copyText && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => copyText(step.command)
  }, "Copy", /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " the command: ", step.title))), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Who can do it:"), " ", step.role, " · ", show(list, step.title)))), shared.map(({
    reason,
    rows: list
  }) => /*#__PURE__*/React.createElement("li", {
    key: reason
  }, /*#__PURE__*/React.createElement("h3", null, "Same cause ", /*#__PURE__*/React.createElement("small", null, checks(list.length))), /*#__PURE__*/React.createElement("p", {
    className: "setup-reason"
  }, reason), /*#__PURE__*/React.createElement("p", null, show(list, 'Checks with the same cause')))), other.length > 0 && /*#__PURE__*/React.createElement("li", null, /*#__PURE__*/React.createElement("p", null, checks(other.length), " ", other.length === 1 ? 'has its' : 'have their', " own cause. ", show(other, 'Unread checks with their own cause')))), /*#__PURE__*/React.createElement("p", {
    className: "muted"
  }, "Checks without a result do not count in the pass rate, so grouping them changes no number."));
}

// State stays in the report navigation stack. No filters, IDs or notes in the URL.
const spoLanes = ['Now', 'Next', 'Verify', 'Review'];
const spoDate = row => row.ObservedAtUtc?.slice(0, 10) || (row.GeneratedUtc ? 'Generated ' + row.GeneratedUtc.slice(0, 10) : row.ReportRefreshDate?.slice(0, 10) || 'Date unknown');
function SpoRecord({
  row,
  navigate
}) {
  return /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      ...row.ref
    })
  }, "Record ", row.ref.ordinal, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " · ", row.Source || row.Kind), " →");
}
const isSpoScanSummary = row => row.Kind === 'Coverage' && row.Source === 'Site scan';
function SpoSources({
  model,
  review,
  refresh,
  navigate
}) {
  const [message, tell] = useState('');
  const {
    tables,
    notes,
    unmatched,
    excluded
  } = review;
  const scan = notes.find(isSpoScanSummary);
  const notices = scan ? notes.filter(row => !isSpoScanSummary(row)) : notes;
  const summary = useMemo(() => {
    const counts = new Map();
    const table = tables.find(t => t.src.fileName === SharePointReview.names[1]);
    if (!table?.rows) return [];
    const index = Object.fromEntries(table.src.headers.map((k, i) => [k, i]));
    for (const row of table.rows) {
      const status = row[index.Status] || 'Unspecified';
      const kind = row[index.ReportType] || row[index.Kind] || 'Review';
      const key = kind + ' · ' + status;
      counts.set(key, (counts.get(key) || 0) + 1);
    }
    return [...counts].sort(([a], [b]) => a.localeCompare(b));
  }, [tables]);
  async function attach(event, src) {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    try {
      const rows = await ReportAssessment.verify(src, file);
      ReportAssessment.attached(model).set(src.sourceId, rows);
      tell('Original CSV verified locally. Reloading clears attached records.');
      refresh();
    } catch (e) {
      tell(e.message);
    }
  }
  return /*#__PURE__*/React.createElement(React.Fragment, null, scan && /*#__PURE__*/React.createElement("div", {
    className: "spo-note"
  }, /*#__PURE__*/React.createElement("h3", null, "Site scan · ", scan.Status), /*#__PURE__*/React.createElement("p", null, scan.Reason, " ", scan.NextStep, " ", /*#__PURE__*/React.createElement(SpoRecord, {
    row: scan,
    navigate: navigate
  }))), tables.map(({
    src,
    local,
    rows,
    error
  }) => /*#__PURE__*/React.createElement("div", {
    key: src.sourceId,
    className: "spo-source"
  }, /*#__PURE__*/React.createElement("strong", null, src.fileName), rows ? /*#__PURE__*/React.createElement(React.Fragment, null, rows.length, " records · ", src.status, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: src.sourceId
    })
  }, "View original records →")) : error || (src.canAttach ? 'Choose the original CSV for local hash verification.' : src.exclusionReason || src.state), local ? /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => {
      ReportAssessment.attached(model).delete(src.sourceId);
      tell('File detached.');
      refresh();
    }
  }, "Detach file") : !rows && !error && src.canAttach && /*#__PURE__*/React.createElement("input", {
    type: "file",
    accept: ".csv",
    "aria-label": 'Choose ' + src.fileName,
    onChange: e => attach(e, src)
  }))), message && /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), !!summary.length && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Review records by source and status"), /*#__PURE__*/React.createElement("p", null, "These are normalized records. Several records may describe one site, person or permission."), summary.map(([key, n]) => /*#__PURE__*/React.createElement("p", {
    key: key
  }, /*#__PURE__*/React.createElement("b", null, n.toLocaleString()), " · ", key))), !!(unmatched || excluded) && /*#__PURE__*/React.createElement("p", null, unmatched, " unmatched or concealed records · ", excluded, " deleted or personal records excluded."), notices.slice(0, 20).map((row, i) => /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "spo-source"
  }, /*#__PURE__*/React.createElement("b", null, row.Status), row.Reason, " ", row.NextStep, /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  }))), notices.length > 20 && /*#__PURE__*/React.createElement("p", null, notices.length - 20, " additional notices in the original review records."));
}
// Scope decisions to a single permission. A new role, audience, grant or
// granting group gets its own review even when the site and reason match.
function spoTaskKey(site, reason, row) {
  return JSON.stringify([site.id, reason.code, ...(row ? [row.ReportType || row.Source, row.WebId, row.LibraryId, row.ScopeId, row.ScopeType, row.GrantId, row.PrincipalType, row.PrincipalId, row.ParentId, row.ParentScopeId, row.Role, row.LinkScope, row.LinkType, row.ExpiresUtc, row.Inheritance] : [])]);
}
// Match saved work to current, available evidence before showing a task.
// Avoid exposing details from stale overrides or a detached Lightweight file.
function SpoSavedWork({
  model,
  overrides,
  navigate
}) {
  const [limit, more] = useState(10);
  const reviews = overrides.siteReviews;
  const tasks = useMemo(() => {
    if (!reviews || !Object.keys(reviews).length) return [];
    const found = new Map();
    const sites = SharePointReview.build(model).sites;
    sites.forEach((site, i) => {
      for (const reason of site.reason) {
        const grants = reason.evidence.filter(r => r.Kind === 'Grant');
        for (const row of grants.length ? grants : [null]) {
          const id = spoTaskKey(site, reason, row);
          const item = reviews[id];
          if (!item || found.has(id)) continue;
          const target = {
            spoSite: site.id,
            spoReason: reason.code,
            spoIndex: Math.floor(i / 20),
            spoTask: id
          };
          found.set(id, {
            id,
            item,
            target,
            title: site.title,
            reason: reason.title,
            role: row?.Role
          });
        }
      }
    });
    return [...found.values()];
  }, [model, reviews]);
  if (!tasks.length) return null;
  return /*#__PURE__*/React.createElement("details", {
    className: "spo-saved"
  }, /*#__PURE__*/React.createElement("summary", null, "Saved SharePoint tasks (", tasks.length, ")"), /*#__PURE__*/React.createElement("p", null, "Based on the available site evidence. Task status does not verify a permission change."), tasks.slice(0, limit).map(({
    id,
    item,
    target,
    title,
    reason,
    role
  }) => /*#__PURE__*/React.createElement("div", {
    key: id
  }, /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('sharepoint', target)
  }, [title, reason, role, item.owner, item.ticket, item.status || 'Open'].filter(Boolean).join(' · '), " →"))), tasks.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More site tasks"));
}
function spoInstructions(site, reason, row) {
  const admin = site.access.owners.channel ? 'Teams administrator' : 'SharePoint administrator';
  const group = row && SpoAccess.isGroup(row);
  const role = ['owner', 'backup', 'ownerGap'].includes(reason.code) ? admin : reason.code === 'overlap' ? 'Site owner and compliance team' : reason.code === 'membership' || group ? 'Group owner and site owner' : site.access.owners.channel ? 'Channel owner' : 'Site owner';
  const question = {
    wide: 'Which group needs to edit this scope, and who only needs Read?',
    broad: 'Is this permission intended for everyone in the recorded audience?',
    external: 'Who sponsors this partner, and which of the recorded access paths are still required?',
    anyone: 'Who needs this link, and can named recipients replace anonymous access?',
    overlap: 'Do the links and sensitivity labels apply to the same items?',
    owner: 'Who can accept responsibility for this workspace and act as backup?',
    ownerGap: 'Can you verify the current owners and their account states?',
    backup: 'Who can act if the current owner is unavailable?',
    stale: 'Is the workspace still in use, and what retention requirements apply?',
    membership: 'Can you provide the dated membership list for this group and its nested groups?'
  }[reason.code] || 'Can you confirm the intended audience and supply recent evidence for this scope?';
  const location = site.access.owners.channel ? 'Check this channel in Teams and its site in SharePoint.' : group ? 'Check the granting scope in SharePoint, then verify the group in Entra or SharePoint.' : 'Review the granting scope in SharePoint and the group membership in Entra or Teams.';
  const impact = 'Changing a group can affect other resources. Record the original role, test with an intended user and be ready to restore approved access.';
  return {
    role,
    question,
    location,
    impact
  };
}
// Graph can report the same write role for edit and create-only links.
function spoAssignment(row) {
  if (!row.LinkType) return row.Role || 'Role unknown';
  if (row.LinkType === 'createOnly') return 'Create-only link';
  return row.LinkType[0].toUpperCase() + row.LinkType.slice(1) + ' link';
}
function SpoPlan({
  site,
  reason,
  ...props
}) {
  const paths = reason.evidence.filter(r => r.Kind === 'Grant');
  const [index, select] = useState(() => Math.max(0, paths.findIndex(r => spoTaskKey(site, reason, r) === props.route.spoTask)));
  const row = paths[index] || paths[0];
  const taskKey = spoTaskKey(site, reason, row);
  const saved = props.overrides.siteReviews?.[taskKey];
  return /*#__PURE__*/React.createElement("details", {
    className: "spo-block",
    open: props.route.spoTask === taskKey || undefined
  }, /*#__PURE__*/React.createElement("summary", null, "Owner and ticket · ", saved?.owner || site.owner || (site.access.owners.channel ? 'Teams administrator' : 'SharePoint administrator'), saved?.profile && /*#__PURE__*/React.createElement("span", null, " · ", saved.profile, " · ", saved.expires > new Date().toISOString().slice(0, 10) ? 'review due ' : 'review expired ', saved.expires)), paths.length > 1 && /*#__PURE__*/React.createElement("label", null, "Assignment for this task", /*#__PURE__*/React.createElement("select", {
    value: index,
    onChange: e => select(+e.target.value)
  }, paths.map((r, i) => /*#__PURE__*/React.createElement("option", {
    key: i,
    value: i
  }, SharePointReview.audience(r), " · ", spoAssignment(r), " · ", r.ScopeType, " · Record ", r.ref.ordinal)))), /*#__PURE__*/React.createElement(SpoTask, {
    key: taskKey,
    ...props,
    site,
    reason,
    taskKey,
    row
  }));
}
function SpoTask({
  site,
  reason,
  taskKey,
  row,
  overrides,
  updateWork,
  copyText,
  notify
}) {
  const plans = overrides.siteReviews || {};
  const [item, set] = useState(() => plans[taskKey] || {});
  const owner = item.owner || site.owner || (site.access.owners.channel ? 'Teams administrator' : 'SharePoint administrator');
  const eligible = !!(row?.ScopeId && !row.verification && row.Role && (row.GrantId || row.PrincipalId || /^(EEEU|Everyone)$/i.test(row.PrincipalType)) && (!row.ParentName && !row.ParentType && row.Inheritance !== 'Indirect' || row.ParentId));
  const today = new Date().toISOString().slice(0, 10);
  const decision = eligible && item.profile;
  const valid = decision && item.approver?.trim() && item.rationale?.trim() && item.expires > today;
  const disposition = !decision ? 'Needs review' : valid ? 'Intended access · review due ' + item.expires + ' (UTC)' : item.expires && item.expires <= today ? 'Review due or expired' : 'Incomplete decision';
  const path = row && [SharePointReview.audience(row), spoAssignment(row), row.ScopeType, row.ScopeId].filter(Boolean).join(' · ');
  const how = spoInstructions(site, reason, row);
  const columns = ['Site', 'Site ID', 'Task', 'Priority', 'Owner', 'Ticket', 'Evidence date', 'Assignment', 'Reason', 'Action', 'Verify', 'Notes', 'Review', 'Intended use', 'Approved by', 'Rationale', 'Review date', 'Task status', 'Required role', 'Owner question', 'Where to check', 'Impact and recovery', 'Assignment reference'];
  // Free text is private. Strip links even when pasted into notes and apply
  // the common spreadsheet safeguards on download.
  const values = [site.title, site.id, reason.title, item.lane || spoLanes[reason.lane], owner, item.ticket, row && reason.evidence.length > 1 ? spoDate(row) : reason.dateLabel, path, reason.why, reason.task, reason.verify, item.notes, disposition, decision, decision && item.approver, decision && item.rationale, decision && item.expires, item.status || 'Open', how.role, how.question, how.location, how.impact, row?.GrantId].map(v => String(v || '').replace(/https?:\/\/\S+/gi, '[link omitted]'));
  const preview = columns.map((k, i) => values[i] ? k + ' · ' + values[i] : '').filter(Boolean).join('\n');
  function save(e) {
    e.preventDefault();
    if (decision && !valid) {
      notify('Enter the approver, reason and a future review date, or clear the intended use.');
      return;
    }
    const saved = decision ? item : {
      owner: item.owner,
      ticket: item.ticket,
      lane: item.lane,
      notes: item.notes,
      status: item.status
    };
    updateWork({
      overrides: {
        ...overrides,
        siteReviews: {
          ...plans,
          [taskKey]: saved
        }
      }
    });
    notify('Site task updated. Save a working copy to keep it.');
  }
  function field(name, title = name[0].toUpperCase() + name.slice(1), type = 'text') {
    return /*#__PURE__*/React.createElement("label", {
      key: name
    }, title, /*#__PURE__*/React.createElement("input", {
      type: type,
      name: name,
      maxLength: ['notes', 'rationale'].includes(name) ? 1000 : 120,
      value: item[name] || '',
      placeholder: name === 'owner' ? owner : '',
      onChange: e => set({
        ...item,
        [name]: e.target.value
      })
    }));
  }
  return /*#__PURE__*/React.createElement("form", {
    onSubmit: save
  }, path && /*#__PURE__*/React.createElement("p", null, path), !site.owner && /*#__PURE__*/React.createElement("p", null, "Ask the ", site.access.owners.channel ? 'Teams' : 'SharePoint', " administrator to identify the responsible owner before changing access."), /*#__PURE__*/React.createElement("div", {
    className: "spo-fields"
  }, ['owner', 'ticket', 'notes'].map(k => field(k)), /*#__PURE__*/React.createElement("label", null, "Task status", /*#__PURE__*/React.createElement("select", {
    name: "status",
    value: item.status || 'Open',
    onChange: e => set({
      ...item,
      status: e.target.value
    })
  }, ['Open', 'Assigned', 'Waiting for owner', 'Ready to verify', 'Closed by owner'].map(label => /*#__PURE__*/React.createElement("option", {
    key: label
  }, label)))), /*#__PURE__*/React.createElement("label", null, "Timing", /*#__PURE__*/React.createElement("select", {
    value: item.lane || '',
    onChange: e => set({
      ...item,
      lane: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "Suggested · ", spoLanes[reason.lane]), ['Now', 'Next', 'Later'].map(label => /*#__PURE__*/React.createElement("option", {
    key: label
  }, label))))), eligible && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("label", null, "Intended use for this assignment", /*#__PURE__*/React.createElement("select", {
    name: "profile",
    value: item.profile || '',
    onChange: e => set({
      ...item,
      profile: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "Needs review"), ['Internal only', 'Approved partner', 'Published resource'].map(label => /*#__PURE__*/React.createElement("option", {
    key: label
  }, label)))), decision && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("div", {
    className: "spo-fields"
  }, field('approver', 'Approved by'), field('rationale'), field('expires', 'Review date', 'date')), /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, disposition, ". This records intent for this path only. Evidence and priorities stay visible."))), /*#__PURE__*/React.createElement("p", null, how.role, " · ", how.question), /*#__PURE__*/React.createElement("p", null, "Task status does not verify a permission change. Private site task only. Save a working copy to retain edits. Verify the audience before sharing this site name, ID and notes."), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Preview ticket"), /*#__PURE__*/React.createElement("p", {
    className: "spo-preview"
  }, preview)), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn primary"
  }, "Save task"), /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: "btn",
    onClick: () => copyText(preview)
  }, "Copy ticket"), /*#__PURE__*/React.createElement("button", {
    type: "button",
    className: "shell-link",
    onClick: () => ReportAssessment.download(ReportAssessment.csv(columns, [values]), 'SharePoint-task.csv')
  }, "Export this task")));
}
function SpoRoute({
  row,
  site,
  navigate
}) {
  const expire = Date.parse(row.ExpiresUtc);
  const expired = Number.isFinite(expire) && expire <= Date.parse(SharePointReview.dates(row));
  return /*#__PURE__*/React.createElement("div", {
    className: "spo-route"
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-path"
  }, [SharePointReview.audience(row), row.ParentType, spoAssignment(row), row.ScopeType || 'Scope unknown'].filter(Boolean).map((part, i) => /*#__PURE__*/React.createElement(React.Fragment, {
    key: i
  }, i > 0 && /*#__PURE__*/React.createElement("span", {
    "aria-hidden": "true"
  }, " → "), /*#__PURE__*/React.createElement("strong", null, part)))), /*#__PURE__*/React.createElement("div", null, [row.Inheritance && 'Inheritance · ' + row.Inheritance, row.ExpiresUtc && 'Expires ' + row.ExpiresUtc.slice(0, 10), spoDate(row)].filter(Boolean).join(' · '), " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  })), row.verification && /*#__PURE__*/React.createElement("p", null, row.verification), !!row.children?.length && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, row.children.length, " inherited records"), row.children.slice(0, 20).map((r, i) => /*#__PURE__*/React.createElement(SpoRecord, {
    key: i,
    row: r,
    navigate: navigate
  })), row.children.length > 20 && /*#__PURE__*/React.createElement("p", null, "First 20 shown. Review all matching parent scope IDs in the source table.")), row.LinkScope && /*#__PURE__*/React.createElement("p", null, SpoSharing.link(row.LinkScope, site.settings, {
    expired
  })), (row.SourceRow || row.ScopeId || row.PrincipalId) && /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Locate this assignment"), row.SourceRow && /*#__PURE__*/React.createElement("p", null, row.Source, " · Original data row ", row.SourceRow), row.ScopeId && /*#__PURE__*/React.createElement("p", null, "Scope reference · ", row.ScopeId), row.PrincipalId && /*#__PURE__*/React.createElement("p", null, "Principal reference · ", row.PrincipalId), row.LibraryId && /*#__PURE__*/React.createElement("p", null, "Library · ", row.LibraryId), row.Source === 'GraphDrivePermissions' && /*#__PURE__*/React.createElement("p", null, "Opaque references identify repeat observations. Use the original library in SharePoint to verify the assignment.")));
}
function SpoSite({
  site,
  props,
  view
}) {
  const [code, select] = useState(props.route.spoFilter || site.id === props.route.spoSite && props.route.spoReason || '');
  const [limit, more] = useState(5);
  const {
    navigate
  } = props;
  const reason = site.reason.find(r => r.code === code) || site.reason[0];
  const settings = site.settings;
  const instructions = spoInstructions(site, reason, reason.evidence.find(r => r.Kind === 'Grant'));
  const onOff = v => /^(true|enabled)$/i.test(v) ? 'On' : /^(false|disabled)$/i.test(v) ? 'Off' : 'Unverified';
  const metrics = Object.entries(SharePointReview.counts).filter(([k]) => site.flags[k] != null);
  const show = site.rows.filter(row => row.Kind !== 'Change');
  const scan = site.coverage.find(row => row.ScopeType === 'Site' && row.ReviewPriority && row.ReviewReason);
  return /*#__PURE__*/React.createElement("section", {
    className: "card spo-detail",
    "aria-label": "Site review"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("h2", null, site.title), /*#__PURE__*/React.createElement("span", {
    className: "spo-priority",
    "data-level": reason.lane
  }, spoLanes[reason.lane])), /*#__PURE__*/React.createElement("p", null, [site.type, site.privacy, site.label, site.owner || site.access.owners.title, reason.dateLabel].filter(Boolean).join(' · ')), scan && /*#__PURE__*/React.createElement("div", {
    className: "spo-note"
  }, /*#__PURE__*/React.createElement("strong", null, "Scan priority · ", scan.ReviewPriority), scan.BatchNumber && /*#__PURE__*/React.createElement(React.Fragment, null, " · Batch ", scan.BatchNumber), scan.ScanOrder && /*#__PURE__*/React.createElement(React.Fragment, null, " · Scan order ", scan.ScanOrder), /*#__PURE__*/React.createElement("p", null, scan.ReviewReason, " Priority determines the inspection order. It does not confirm oversharing. ", /*#__PURE__*/React.createElement(SpoRecord, {
    row: scan,
    navigate: navigate
  }))), /*#__PURE__*/React.createElement(SpoOwnerPanel, {
    site,
    navigate
  }), view === 'changes' && /*#__PURE__*/React.createElement("div", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("h3", null, "Changes in recorded access"), site.changes.slice(0, limit).map((row, i) => /*#__PURE__*/React.createElement("div", {
    key: i
  }, /*#__PURE__*/React.createElement("b", null, {
    ContextChanged: 'Context changed',
    CoverageChanged: 'Coverage changed',
    NotComparable: 'Not comparable'
  }[row.Status] || row.Status), " · ", row.Dimension || 'Grant', " · ", row.Reason, " ", row.NextStep, /*#__PURE__*/React.createElement("p", null, row.PreviousUtc?.slice(0, 10) || 'Unknown', " ", row.PreviousRole, " ", row.PreviousLinkScope, " → ", spoDate(row), " ", row.Role, " ", row.LinkScope, " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  })), Number(row.OtherRoutes) > 0 && /*#__PURE__*/React.createElement("p", null, ReportAssessment.count(Number(row.OtherRoutes), 'other recorded path'), " for this subject. Verify them before closing."))), site.changes.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More changes")), view === 'coverage' && /*#__PURE__*/React.createElement("div", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("h3", null, "Evidence in this run"), show.slice(0, limit).map((row, i) => /*#__PURE__*/React.createElement("div", {
    key: i
  }, /*#__PURE__*/React.createElement("b", null, row.ReportType || row.Source || row.Kind), " · ", spoDate(row), " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  }), row.Kind === 'Inventory' && /*#__PURE__*/React.createElement("p", null, row.InventorySource, " ", row.InventoryStatus, " · ", row.OwnerSource || 'Owner source unknown', " · Last activity ", row.LastActivityDate || 'unavailable', " · ", row.FileCount || 'Unknown', " files · ", row.StorageUsedMB || 'Unknown', " MB"), row.Kind === 'Label' && /*#__PURE__*/React.createElement("p", null, row.LabelName || 'Label unspecified', " · ", row.LabelCount ?? 'Unknown', " files"), row.Kind === 'Activity' && /*#__PURE__*/React.createElement("p", null, row.ActivityCount, " events · ", row.LinkScope || row.PrincipalType || 'Audience unavailable', " · ", row.WindowDays || 'Unknown', " days"), row.Kind === 'Coverage' && row.Inspected != null && /*#__PURE__*/React.createElement("p", null, row.Inspected, " libraries, folders and files inspected · ", row.Skipped || 0, " skipped · ", row.Failed || 0, " failed · ", row.Capped || 0, " capped"), row.IngestedUtc && /*#__PURE__*/React.createElement("p", null, "Imported ", row.IngestedUtc.slice(0, 10), row.Filters ? ' · Filtered scope' : '', row.RowLimit ? ' · Source limit ' + row.RowLimit + ' rows' : '', row.RosterStatus ? ' · Roster ' + row.RosterStatus + ' · ' + row.ExpectedCount + ' expected' : ''), row.verification && /*#__PURE__*/React.createElement("p", null, row.verification), row.Reason && /*#__PURE__*/React.createElement("p", null, row.Reason, " ", row.NextStep))), show.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More records")), site.reason.length > 1 && /*#__PURE__*/React.createElement("label", null, "Review reason", /*#__PURE__*/React.createElement("select", {
    value: reason.code,
    onChange: e => select(e.target.value)
  }, site.reason.map(r => /*#__PURE__*/React.createElement("option", {
    value: r.code,
    key: r.code
  }, r.title)))), /*#__PURE__*/React.createElement("div", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("h3", null, reason.title), /*#__PURE__*/React.createElement("p", null, reason.why), !!reason.evidence.length && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("strong", null, "Supporting evidence"), reason.evidence.slice(0, limit).map((row, i) => /*#__PURE__*/React.createElement(SpoRecord, {
    key: i,
    row,
    navigate
  })), reason.evidence.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More evidence")), !!metrics.length && /*#__PURE__*/React.createElement("div", {
    className: "spo-metrics"
  }, metrics.map(([k, label]) => /*#__PURE__*/React.createElement("span", {
    key: k
  }, /*#__PURE__*/React.createElement("b", null, site.flags[k]), " ", label))), site.principals.slice(0, limit).map((row, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, row.ReportType, " · ", row.PrincipalId, " · Whole site ", row.SiteShared || 'unknown', " · ", row.DirectItems ?? 'Unknown', " direct items · ", row.IndirectItems ?? 'Unknown', " indirect · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  }))), site.routes.slice(0, limit).map((row, i) => /*#__PURE__*/React.createElement(SpoRoute, {
    key: i,
    site,
    row,
    navigate
  })), site.routes.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More access paths (", site.routes.length - limit, ")"), onOff(site.policy.RestrictedContentDiscovery) === 'On' && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "Restricted Content Discovery is on. Existing permissions still apply."), onOff(site.policy.RestrictedAccessControl) === 'On' && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "Restricted Access Control is on. Verify group eligibility before concluding that an assigned permission is usable."), !site.known && !site.outside && reason.code !== 'gap' && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "No permission evidence for this site. Review coverage before drawing an access conclusion."), site.coverage.slice(0, 5).map((row, i) => /*#__PURE__*/React.createElement("div", {
    key: i,
    className: "spo-note"
  }, /*#__PURE__*/React.createElement("b", null, row.Status), " · ", row.Reason, " ", row.NextStep, " ", /*#__PURE__*/React.createElement(SpoRecord, {
    row,
    navigate
  })))), /*#__PURE__*/React.createElement(SpoReach, {
    site,
    navigate,
    query: props.route.search
  }), /*#__PURE__*/React.createElement("div", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("h3", null, "Owner action"), /*#__PURE__*/React.createElement("p", null, reason.task), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("b", null, instructions.role), " · ", instructions.question), /*#__PURE__*/React.createElement("p", null, instructions.location, " ", instructions.impact)), /*#__PURE__*/React.createElement("div", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("h3", null, "How to verify"), /*#__PURE__*/React.createElement("p", null, reason.verify)), /*#__PURE__*/React.createElement(SpoPlan, {
    key: reason.code,
    ...props,
    site,
    reason
  }), /*#__PURE__*/React.createElement("details", {
    className: "spo-block"
  }, /*#__PURE__*/React.createElement("summary", null, "Sharing and Copilot discovery"), /*#__PURE__*/React.createElement("dl", null, Object.entries({
    'Organization limit': settings.organization,
    'Site setting': settings.configured,
    'External sharing limit': settings.effective,
    'Default link': settings.defaultLink,
    'Restricted Content Discovery': onOff(site.policy.RestrictedContentDiscovery),
    'Restricted Access Control': onOff(site.policy.RestrictedAccessControl),
    'Site classification': site.label || 'Unknown',
    'Site collection ID': site.id
  }).map(([name, v]) => /*#__PURE__*/React.createElement("div", {
    key: name
  }, /*#__PURE__*/React.createElement("dt", null, name), /*#__PURE__*/React.createElement("dd", null, v)))), /*#__PURE__*/React.createElement(SpoProtection, {
    site,
    navigate,
    model: props.model
  }), /*#__PURE__*/React.createElement("p", null, SpoSharing.limits), /*#__PURE__*/React.createElement("p", null, SpoSharing.guidance), /*#__PURE__*/React.createElement("p", null, "Restricted Content Discovery and Restricted SharePoint Search limit discovery while permissions remain in place. Restricted Access Control also requires eligibility in the allowed groups. Verify memberships, channel sites, DLP scope and exceptions independently.")));
}

// The comparison also records every path that stayed the same and every one it could not compare. Only
// a new, wider, narrower or removed path is a change (#1416). Null when the rows are not in the report.
function spoChanged(model, source) {
  const rows = source && ReportAssessment.tableFor(model, source).rows,
    at = source?.headers?.indexOf('Status');
  return rows && at >= 0 ? rows.filter(cells => ['New', 'Expanded', 'Narrowed', 'Removed'].includes(cells[at])).length : null;
}
function SpoEntry({
  model,
  navigate,
  view = 'sites'
}) {
  const {
    spo,
    spoChanges
  } = reportSections(model);
  if (!spo.length || view === 'changes' && !spoChanges) return null;
  const source = spo.find(({
    src
  }) => src.fileName === SharePointReview.names[view === 'changes' ? 2 : 0])?.src;
  const n = view === 'changes' ? spoChanged(model, source) : source?.rowCount;
  const count = view !== 'changes' ? n > 0 && n.toLocaleString() + ' inventory records' : n == null ? '' : n ? n.toLocaleString() + (n === 1 ? ' change' : ' changes') : 'no permission changes found';
  return /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('sharepoint', {
      spoView: view
    })
  }, view === 'changes' ? 'Review SharePoint permission changes' : 'Review SharePoint sites', count ? ' · ' + count : '', " →");
}
// Microsoft hides these names by default. Only the inventory listed by an
// application is certain: a delegated account can also lack the reporting role.
function SpoPrivacyNotice({
  privacy,
  listed
}) {
  const app = /^Sites/.test(privacy.source);
  return /*#__PURE__*/React.createElement("section", {
    className: "card spo-privacy",
    "aria-labelledby": "spo-privacy-title"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "spo-privacy-title"
  }, "Microsoft 365 is hiding names in usage reports"), /*#__PURE__*/React.createElement("p", null, "The tenant’s report privacy setting ", app ? 'is' : 'appears to be', " on, so ", privacy.records ? privacy.records.toLocaleString() + ' usage record' + (privacy.records === 1 ? '' : 's') : 'usage records', " could not be matched to a site. ", listed ? 'Reported owners, last activity, file counts and site types are missing on this page. Site names and permissions come from other sources and are not affected.' : 'The site list came only from those records, so no sites can be shown. A run with an app registration lists sites directly.'), /*#__PURE__*/React.createElement("p", null, /*#__PURE__*/React.createElement("b", null, "To include them:"), " in the ", /*#__PURE__*/React.createElement("a", {
    href: "https://admin.microsoft.com",
    target: "_blank",
    rel: "noopener noreferrer"
  }, "Microsoft 365 admin center ↗"), ", open ", /*#__PURE__*/React.createElement("b", null, "Settings → Org settings → Services → Reports"), ", clear ", /*#__PURE__*/React.createElement("b", null, "Conceal user, group, and site names in all reports"), " and save. Wait a few minutes, then run the assessment again. A Global Administrator has to make the change. The change shows real names to everyone who can read usage reports, so check your privacy requirements first. You can turn it back on after the run."), !app && /*#__PURE__*/React.createElement("p", null, "If the setting is already off, the signed-in account may need the Reports Reader role."));
}
function SharePointPage(props) {
  const {
    model,
    route,
    navigate
  } = props;
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const {
    spoView: view = 'sites',
    spoScope: scope = 'all',
    search = '',
    spoAudience = '',
    spoDay = 180,
    spoIndex = 0,
    spoFilter = ''
  } = route;
  const review = useMemo(() => SharePointReview.build(model, spoDay), [model, revision, spoDay]);
  const {
    sites,
    tables,
    notes
  } = review;
  const checks = model.findings.filter(r => /^SPO-/.test(r.checkId) && !r.hidden);
  const config = model.data.sharepointConfig || {};
  const update = patch => navigate('sharepoint', {
    ...route,
    spoIndex: 0,
    ...patch
  }, true);
  const pilot = new Set(route.spoPilot || []);
  const kinds = [...new Set(sites.map(s => s.type || 'Unknown'))].sort();
  const labels = [...new Set(sites.map(s => s.label || 'Unverified'))].sort();
  const matches = sites.filter(site => (!route.spoLabel || (site.label || 'Unverified') === route.spoLabel) && (!route.spoType || (site.type || 'Unknown') === route.spoType) && (!route.spoOwner || site.access.owners.status === route.spoOwner) && (!pilot.size || pilot.has(site.id) || site.access.search.some(s => pilot.has(s.toLowerCase())) || site.principals.some(r => pilot.has(r.PrincipalId?.toLowerCase()) || pilot.has(r.SubjectKey?.toLowerCase()))) && (view !== 'changes' || site.changes.length) && (!spoAudience || site.tags.includes(spoAudience)) && (!spoFilter || site.reason.some(r => r.code === spoFilter)) && (!search || [site.title, site.id, site.owner, site.reportedOwner, site.label, site.type, site.privacy, ...site.tags, ...site.access.search, ...site.reason.map(r => r.title), ...site.routes.map(r => r.PrincipalId), ...site.principals.map(r => r.PrincipalId)].some(v => v?.toLowerCase().includes(search.toLowerCase()))));
  const changes = view === 'changes';
  const withChanges = (...states) => matches.filter(s => s.changes.some(r => states.includes(r.Status)));
  const groups = changes ? {
    all: matches,
    more: withChanges('New', 'Expanded'),
    less: withChanges('Removed', 'Narrowed'),
    same: withChanges('Persistent'),
    context: withChanges('ContextChanged'),
    unclear: withChanges('CoverageChanged', 'NotComparable')
  } : {
    all: matches,
    known: matches.filter(s => s.known),
    detail: matches.filter(s => s.detail),
    ...(sites.some(s => !s.known && s.outside) ? {
      outside: matches.filter(s => !s.known && s.outside)
    } : {}),
    gap: matches.filter(s => !s.known && !s.outside)
  };
  const countLabels = changes ? {
    all: 'sites compared',
    more: 'new or expanded',
    less: 'narrowed or removed',
    same: 'paths persist',
    context: 'policy or owner changes',
    unclear: 'comparison gaps'
  } : {
    all: 'sites in scope',
    known: 'with permission data',
    detail: 'with recorded paths',
    ...(groups.outside ? {
      outside: 'with data outside the report'
    } : {}),
    gap: 'without permission data'
  };
  const visible = groups[scope] || matches;
  const page = Math.min(spoIndex, Math.max(0, Math.ceil(visible.length / 20) - 1));
  const shown = visible.slice(page * 20, page * 20 + 20);
  const selected = shown.find(s => s.id === route.spoSite) || shown[0];
  const tags = [...new Set(sites.flatMap(s => s.tags))].sort();
  const reasons = new Map(sites.flatMap(s => s.reason.map(r => [r.code, r.title])));
  const usageOnly = sites.some(s => s.inventory?.InventoryStatus === 'UsageOnly');
  const partial = review.unmatched || notes.some(row => !isSpoScanSummary(row) || row.Status !== 'Complete') || tables.some(t => t.src.status !== 'Complete' || !t.rows) || sites.some(s => s.inventory?.InventoryStatus === 'Partial' || s.coverage.length > 0);
  const views = {
    sites: 'Sites',
    audience: 'By audience',
    coverage: 'Coverage'
  };
  if (reportSections(model).spoChanges) views.changes = 'Changes';
  const choose = key => update({
    spoView: key,
    spoIndex: page,
    spoScope: changes !== (key === 'changes') ? 'all' : scope
  });
  return /*#__PURE__*/React.createElement("section", {
    className: "spo-page"
  }, /*#__PURE__*/React.createElement("div", {
    className: "ex-between"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("p", {
    className: "eyebrow"
  }, "Access review"), /*#__PURE__*/React.createElement("h1", null, "SharePoint Online")), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, !!checks.length && /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: () => ReportAssessment.explore(navigate, checks, 'SharePoint')
  }, "Review ", ReportAssessment.count(checks.length, 'tenant check'), " →"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, "Collection details →"))), review.privacy && /*#__PURE__*/React.createElement(SpoPrivacyNotice, {
    privacy: review.privacy,
    listed: sites.length > 0
  }), /*#__PURE__*/React.createElement("div", {
    className: "flex spo-policy"
  }, /*#__PURE__*/React.createElement("span", null, "External sharing · ", /*#__PURE__*/React.createElement("b", null, config.SharingLevel || 'Unknown')), /*#__PURE__*/React.createElement("span", null, "Default link · ", /*#__PURE__*/React.createElement("b", null, config.DefaultLinkType || 'Unknown'))), (!sites.length || view === 'coverage' || tables.some(t => t.local || !t.rows)) && /*#__PURE__*/React.createElement("div", {
    className: "card spo-sources"
  }, /*#__PURE__*/React.createElement("h2", null, sites.length ? 'Review sources' : 'Site permissions need separate evidence'), /*#__PURE__*/React.createElement(SpoSources, {
    model,
    review,
    refresh,
    navigate
  }), /*#__PURE__*/React.createElement("p", null, "Organization-wide settings describe how sharing is allowed. To see who has access, review permissions for individual sites."), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "How to collect site permissions"), /*#__PURE__*/React.createElement("p", null, "Run ", /*#__PURE__*/React.createElement("code", null, "-Section Collaboration -SharePointReview"), " for site inventory. Use ", /*#__PURE__*/React.createElement("code", null, "-SharePointInspectAll"), " to inspect all eligible sites in batches or ", /*#__PURE__*/React.createElement("code", null, "-SharePointInspectSites 5"), " for up to five sites. Both start with the strongest signs of oversharing."), /*#__PURE__*/React.createElement("p", null, "Use ", /*#__PURE__*/React.createElement("code", null, "-SharePointSelectSites"), " to pick sites by number, specify ", /*#__PURE__*/React.createElement("code", null, "-SharePointSiteUrl"), " or import local exports with ", /*#__PURE__*/React.createElement("code", null, "-SharePointReportPath"), ". Add ", /*#__PURE__*/React.createElement("code", null, "-SharePointResolveAccess"), " to verify owner accounts and expand observed groups."), /*#__PURE__*/React.createElement("p", null, SpoSharing.guidance))), !!sites.length && /*#__PURE__*/React.createElement(React.Fragment, null, sites.some(s => s.inventory?.ActivitySource === 'UnsupportedCloud') && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "Site usage reports are unavailable in this Graph cloud. Verify activity and owners independently."), sites.some(s => s.inventory?.InventorySource === 'Search') && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "Site search returned sites visible to the signed-in account. Other sites may be missing. Concealed usage records were kept separate."), usageOnly && /*#__PURE__*/React.createElement("p", {
    className: "spo-note"
  }, "The inventory comes from usage reports. It can omit sites and conceal identities. Counts cover matched sites in this run."), !!partial && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning"
  }, "Some records are unavailable or outside this review. ", /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => choose('coverage')
  }, "Check coverage →")), /*#__PURE__*/React.createElement("div", {
    className: "tabs",
    role: "group",
    "aria-label": "SharePoint review"
  }, Object.entries(views).map(([key, label]) => /*#__PURE__*/React.createElement("button", {
    key: key,
    "aria-pressed": view === key,
    onClick: () => choose(key)
  }, label))), view === 'changes' && /*#__PURE__*/React.createElement("p", null, "Each count covers distinct sites. A site can appear in several groups. Only comparable, newer evidence can verify a change. A removed path can leave other access in place. Use ", /*#__PURE__*/React.createElement("code", null, "-AutoBaseline"), " on both runs."), /*#__PURE__*/React.createElement("div", {
    className: "spo-filters"
  }, /*#__PURE__*/React.createElement("label", null, "Search sites, owners and IDs", /*#__PURE__*/React.createElement("input", {
    type: "search",
    value: search,
    onChange: e => update({
      search: e.target.value
    })
  })), /*#__PURE__*/React.createElement("label", null, "Audience", /*#__PURE__*/React.createElement("select", {
    value: spoAudience,
    onChange: e => update({
      spoAudience: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All audiences"), tags.map(x => /*#__PURE__*/React.createElement("option", {
    key: x
  }, x)))), /*#__PURE__*/React.createElement("label", null, "Reason", /*#__PURE__*/React.createElement("select", {
    value: spoFilter,
    onChange: e => update({
      spoFilter: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All reasons"), [...reasons].map(([id, label]) => /*#__PURE__*/React.createElement("option", {
    key: id,
    value: id
  }, label)))), /*#__PURE__*/React.createElement("label", null, "Ownership", /*#__PURE__*/React.createElement("select", {
    value: route.spoOwner || '',
    onChange: e => update({
      spoOwner: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All ownership states"), /*#__PURE__*/React.createElement("option", {
    value: "NoActiveOwner"
  }, "No active owner"), /*#__PURE__*/React.createElement("option", {
    value: "SingleOwner"
  }, "One enabled owner"), /*#__PURE__*/React.createElement("option", {
    value: "MultipleOwners"
  }, "Multiple owners"), /*#__PURE__*/React.createElement("option", {
    value: "Unverified"
  }, "Unverified"))), /*#__PURE__*/React.createElement("label", null, "Site type", /*#__PURE__*/React.createElement("select", {
    value: route.spoType || '',
    onChange: e => update({
      spoType: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All site types"), kinds.map(k => /*#__PURE__*/React.createElement("option", {
    key: k
  }, k)))), labels.some(label => label !== 'Unverified') && /*#__PURE__*/React.createElement("label", null, "Site label", /*#__PURE__*/React.createElement("select", {
    value: route.spoLabel || '',
    onChange: e => update({
      spoLabel: e.target.value
    })
  }, /*#__PURE__*/React.createElement("option", {
    value: ""
  }, "All labels"), labels.map(label => /*#__PURE__*/React.createElement("option", {
    key: label
  }, label)))), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('sharepoint', {
      spoView: view
    }, true)
  }, "Reset filters")), (view === 'audience' || pilot.size > 0) && /*#__PURE__*/React.createElement(SpoPilot, {
    model,
    route,
    update
  }), view === 'coverage' && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("label", null, "Inactivity threshold", /*#__PURE__*/React.createElement("select", {
    value: spoDay,
    onChange: e => update({
      spoDay: +e.target.value,
      spoFilter: ''
    })
  }, [30, 90, 180, 365].map(n => /*#__PURE__*/React.createElement("option", {
    value: n,
    key: n
  }, n, " days")))), /*#__PURE__*/React.createElement("p", null, "Counts cover matched site IDs. An item-level grant does not imply a complete scan.")), /*#__PURE__*/React.createElement("div", {
    className: "spo-counts",
    role: "group",
    "aria-label": changes ? 'Changes by site' : 'Permission evidence'
  }, Object.entries(countLabels).map(([id, label]) => /*#__PURE__*/React.createElement("button", {
    key: id,
    "aria-pressed": scope === id,
    onClick: () => update({
      spoScope: id
    })
  }, /*#__PURE__*/React.createElement("b", null, groups[id].length), " ", label))), selected ? /*#__PURE__*/React.createElement("div", {
    className: "spo-layout"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("div", {
    className: "spo-list",
    role: "group",
    "aria-label": "Prioritized sites"
  }, shown.map(s => /*#__PURE__*/React.createElement("button", {
    key: s.id,
    "aria-pressed": s === selected,
    onClick: () => update({
      spoSite: s.id,
      spoIndex: page
    })
  }, /*#__PURE__*/React.createElement("strong", null, s.title), /*#__PURE__*/React.createElement("span", {
    className: "spo-priority",
    "data-level": s.reason[0].lane
  }, spoLanes[s.reason[0].lane]), /*#__PURE__*/React.createElement("span", null, view === 'coverage' ? s.detail ? 'Recorded paths' : s.known ? 'Site summary' : s.outside ? 'Data outside the report' : 'Unverified permissions' : view === 'audience' ? s.tags.join(' · ') || 'Audience unknown' : view === 'changes' ? s.changes[0]?.Status : s.reason[0].title), /*#__PURE__*/React.createElement("small", null, s.owner || (s.reportedOwner && !s.access.owners.observed.length ? 'Reported · ' + s.reportedOwner : s.access.owners.title), s.dateLabel ? ' · ' + s.dateLabel : '')))), visible.length > 20 && /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: !page,
    onClick: () => update({
      spoIndex: page - 1
    })
  }, "Previous"), page + 1, " / ", Math.ceil(visible.length / 20), /*#__PURE__*/React.createElement("button", {
    className: "btn",
    disabled: (page + 1) * 20 >= visible.length,
    onClick: () => update({
      spoIndex: page + 1
    })
  }, "Next"))), /*#__PURE__*/React.createElement(SpoSite, {
    key: selected.id + '|' + spoFilter,
    site: selected,
    view,
    props
  })) : /*#__PURE__*/React.createElement("p", {
    className: "card",
    role: "status"
  }, view === 'changes' && !sites.some(s => s.changes.length) ? 'No comparison records are available. Check the earlier baseline and review sources.' : 'No sites match this selection.')));
}
reportViews.sharepoint = SharePointPage;

// Reconstruct observed paths within a single site, using only typed keys.
// Membership does not imply the user can sign in, redeem a link or use Copilot.
const SpoAccess = (() => {
  const roles = {
    GroupOwner: 'Microsoft 365 group owners',
    ChannelOwner: 'Channel owners',
    SiteAdmin: 'Site collection administrators',
    BusinessContact: 'Business contact',
    PrimaryAdmin: 'Primary administrator',
    Reported: 'Usage report contact'
  };
  const isGroup = r => /^(Group|SharePointGroup|Security group|Microsoft 365 group|SharePoint group)$/i.test(r.PrincipalType);
  const tag = key => String(key || '').slice(0, 10);
  const label = row => row.PrincipalLabel || (row.PrincipalType === 'Guest' ? 'Guest ' : 'Account ') + tag(row.SubjectKey);
  const stamp = row => Date.parse(row.ObservedAtUtc);
  const latest = rows => {
    const last = rows.reduce((t, r) => stamp(r) > t ? stamp(r) : t, -Infinity);
    return rows.filter(r => !Number.isFinite(stamp(r)) || stamp(r) === last);
  };
  function index(rows, field) {
    const map = new Map();
    for (const row of rows) {
      const key = row[field];
      if (!key) continue;
      if (!map.has(key)) map.set(key, []);
      map.get(key).push(row);
    }
    return map;
  }
  // A missing row count, truncated upload, reused old roster, conflicting
  // account state or hidden source can never establish absence.
  function roster(records, kind) {
    const summaries = latest(records.filter(r => r.Kind === (kind === 'Member' ? 'GroupRoster' : 'OwnerRoster')));
    const head = summaries[0];
    const all = records.filter(r => r.Kind === kind);
    const rows = head ? all.filter(r => stamp(r) === stamp(head) && r.Source === head.Source) : latest(all);
    const people = index(rows, 'SubjectKey');
    const entries = [];
    let complete = !!head && summaries.length === 1 && head.RosterStatus === 'Complete' && !head.verification && /^\d+$/.test(head.ExpectedCount) && Number(head.ExpectedCount) === people.size && !all.some(r => !(stamp(r) <= stamp(head)) || r.Source !== head.Source && stamp(r) === stamp(head)) && !rows.some(r => !r.SubjectKey || r.verification);
    for (const list of people.values()) {
      const first = list[0];
      if (list.some(r => r.AccountState !== first.AccountState || r.PrincipalType !== first.PrincipalType)) {
        complete = false;
        continue;
      }
      if (!isGroup(first) && !['Enabled', 'Disabled', 'Deleted'].includes(first.AccountState)) complete = false;
      entries.push(first);
    }
    return {
      head,
      entries,
      complete,
      records: [...summaries, ...rows]
    };
  }
  function ownership(rows, inventory, policy) {
    const rosters = index(rows.filter(r => r.Kind === 'OwnerRoster' || r.Kind === 'Owner'), 'OwnerRole');
    const lists = new Map([...rosters].map(([role, records]) => [role, roster(records, 'Owner')]));
    const channel = /channel/i.test(policy.SiteKind || '') || /^TEAMCHANNEL/i.test(inventory?.SiteType || '') || lists.has('ChannelOwner');
    const primary = channel ? 'ChannelOwner' : policy.SiteKind === 'Group' || inventory?.GroupId || lists.has('GroupOwner') ? 'GroupOwner' : 'SiteAdmin';
    const main = lists.get(primary);
    const observed = [...lists.values()].flatMap(list => list.records);
    const active = main?.entries.filter(r => !r.verification && r.AccountState === 'Enabled') || [];
    const disabled = main?.entries.filter(r => !r.verification && ['Disabled', 'Deleted'].includes(r.AccountState)) || [];
    const conflict = primary === 'SiteAdmin' && lists.get('PrimaryAdmin')?.entries.some(r => !r.verification && r.AccountState === 'Enabled' && !active.some(u => u.SubjectKey === r.SubjectKey));
    const verified = !!main?.complete && !conflict;
    const status = !verified ? 'Unverified' : !active.length ? 'NoActiveOwner' : active.length === 1 ? 'SingleOwner' : 'MultipleOwners';
    const title = !verified ? 'Owner verification incomplete' : !active.length ? 'No active ' + (channel ? 'channel owner' : primary === 'GroupOwner' ? 'group owner' : 'site administrator') : active.length === 1 ? 'One enabled owner' : active.length + ' enabled owners';
    const business = lists.get('BusinessContact')?.entries.find(r => !r.verification && r.AccountState === 'Enabled');
    const contact = business || active[0];
    return {
      channel,
      primary,
      main,
      lists,
      observed,
      active,
      disabled,
      status,
      title,
      verified,
      contact: contact?.PrincipalLabel || '',
      ids: new Set(observed.filter(r => r.Kind === 'Owner').map(r => r.SubjectKey))
    };
  }
  function collapse(routes) {
    const parents = new Map(),
      result = [];
    const key = (r, id) => JSON.stringify([r.ReportType || r.Source, r.WebId, r.LibraryId, id, r.PrincipalType, r.SubjectKey || r.PrincipalId, r.Role, r.ObservedAtUtc, r.GeneratedUtc]);
    for (const r of routes) {
      if (r.Inheritance === 'Inherited' || !r.ScopeId || !(r.SubjectKey || r.PrincipalId) || r.verification) continue;
      const k = key(r, r.ScopeId);
      parents.set(k, parents.has(k) ? null : r);
    }
    for (const r of routes) {
      const parent = r.Inheritance === 'Inherited' && r.ParentScopeId && !r.verification && parents.get(key(r, r.ParentScopeId));
      if (parent && r.GrantId && r.GrantId === parent.GrantId) (parent.children ||= []).push(r);else result.push(r);
    }
    return result;
  }
  function resolve(rows, inventory, policy, routes, budget) {
    const owners = ownership(rows, inventory, policy);
    const groupRows = index(rows.filter(r => ['GroupRoster', 'Member'].includes(r.Kind)), 'GroupKey');
    const groups = new Map([...groupRows].map(([id, entries]) => [id, roster(entries, 'Member')]));
    const accounts = index(rows.filter(r => r.Kind === 'Person'), 'SubjectKey');
    const eligibility = index(rows.filter(r => r.Kind === 'Eligibility'), 'SubjectKey');
    const paths = [],
      people = new Set(),
      gaps = new Set(),
      search = new Set(),
      aliases = new Map(),
      tags = new Set();
    const eligible = /^true$/i.test(policy.RestrictedAccessControl);
    for (const row of owners.observed) if (row.PrincipalLabel) search.add(row.PrincipalLabel);
    for (const list of groups.values()) {
      for (const entry of list.entries) if (entry.PrincipalLabel) aliases.set(entry.SubjectKey, entry.PrincipalLabel);
    }
    function accountFor(r) {
      const direct = latest(accounts.get(r.SubjectKey) || []);
      return direct.length === 1 && !direct[0].verification ? direct[0] : r;
    }
    function trace(grant, node, chain, refs) {
      if (++budget.steps > 100000 || paths.length >= 5000) {
        gaps.add('Path limit reached. Review a smaller selection.');
        return false;
      }
      const id = node.SubjectKey;
      if (id) search.add(id);
      if (node.PrincipalLabel) search.add(node.PrincipalLabel);
      if (isGroup(node)) {
        if (!id) {
          gaps.add('Missing group identifier. Obtain a roster and assignment with matching IDs.');
          return;
        }
        const group = groups.get(id);
        const name = group?.head?.GroupLabel || node.PrincipalLabel || (node.PrincipalType === 'SharePointGroup' ? 'SharePoint group ' : 'Group ') + tag(id);
        search.add(name);
        if (chain.some(g => g.id === id)) {
          gaps.add('Membership cycle at ' + name + '. The repeated branch was stopped.');
          return;
        }
        if (chain.length >= 8) {
          gaps.add('Nested groups exceed eight levels. Verify the remaining branch.');
          return;
        }
        if (!group) {
          gaps.add(name + ' has no matching membership evidence.');
          return;
        }
        const head = group.head;
        if (!group.complete) gaps.add(name + ' · ' + (head?.RosterStatus === 'Hidden' ? 'hidden membership' : 'incomplete or conflicting membership'));
        if (head?.verification && head.verification !== 'Source coverage is limited.' || head?.RosterStatus === 'Hidden') return;
        const next = [...chain, {
          id,
          name,
          kind: head?.GroupKind || node.PrincipalType
        }];
        for (const child of group.entries) {
          if (child.verification) {
            gaps.add('An outdated or limited member record needs verification.');
            continue;
          }
          if (trace(grant, child, next, [...refs, ...(head ? [head] : []), child]) === false) return false;
        }
        return;
      }
      if (!id || !['User', 'Guest', 'Unclassified', 'ExternalParticipant'].includes(node.PrincipalType)) return;
      const user = accountFor(node);
      const rights = latest(eligibility.get(id) || []);
      const eligibilityRow = rights.length === 1 && !rights[0].verification ? rights[0] : null;
      const allowed = eligible ? eligibilityRow?.Eligibility || 'Unknown' : null;
      const evidence = [...refs, ...(node !== user ? [user] : []), ...(eligible && eligibilityRow ? [eligibilityRow] : [])];
      const guest = user.PrincipalType === 'Guest',
        external = user.PrincipalType === 'ExternalParticipant';
      const name = aliases.get(id) || label(user);
      if (guest) tags.add('Guest');
      if (external) tags.add('External participant');
      if (chain.length > 1) tags.add('Nested group');
      if (owners.ids.has(id) && chain.length) tags.add('Owner and member');
      if (!user.AccountState || user.AccountState === 'Unknown' || user.PrincipalType === 'Unclassified') gaps.add('Some account states or user types are unknown.');
      search.add(name);
      people.add(id);
      paths.push({
        grant,
        id,
        user,
        name,
        chain,
        evidence,
        allowed,
        guest,
        external,
        owner: owners.ids.has(id)
      });
    }
    for (const grant of routes) {
      if (grant.verification) continue;
      if (trace(grant, grant, [], [grant]) === false) break;
    }
    return {
      paths,
      people,
      owners,
      groups,
      gaps: [...gaps],
      search: [...search],
      tags: [...tags]
    };
  }
  return {
    resolve,
    collapse,
    roles,
    label,
    isGroup,
    tag
  };
})();

// A site review is operational evidence. It never creates scored findings.
// Use run-local source references for drilldowns, stable IDs for site joins.
const SharePointReview = (() => {
  const names = ['31-SharePoint-Inventory.csv', '31b-SharePoint-Review.csv', '31c-SharePoint-Changes.csv'];
  const guid = value => /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value) && value !== '00000000-0000-0000-0000-000000000000';
  const value = (row, key) => String(row[key] ?? '').trim();
  const count = text => /^\d+$/.test(text) && Number.isSafeInteger(+text) ? Number(text) : null;
  const yes = text => /^(true|yes|enabled|1)$/i.test(text);
  function identity(row) {
    const parts = value(row, 'SiteId').toLowerCase().split(',');
    const id = value(row, 'SiteCollectionId').toLowerCase();
    const key = parts.length === 3 && guid(parts[2]) ? parts[1] : parts.length === 1 ? parts[0] : null;
    if (key === null || id && key && id !== key || !guid(id || key)) return null;
    return id || key;
  }
  function sources(model) {
    if (ReportDelivery.boundary(model).blocked) return [];
    return ReportAssessment.sources(model).filter(s => names.includes(s.fileName)).map(src => {
      const table = ReportAssessment.tableFor(model, src);
      const keys = src.headers.map(h => h.toLowerCase());
      if (new Set(keys).size !== keys.length || !keys.includes('siteid') || src.fileName !== names[0] && !keys.includes('kind')) {
        return {
          src,
          error: 'The original columns are unavailable or ambiguous.'
        };
      }
      return {
        src,
        ...table
      };
    });
  }
  const dates = row => row.ObservedAtUtc || row.GeneratedUtc || row.ReportRefreshDate || '';
  const roleNames = {
    eeeu: 'Everyone except external users',
    everyone: 'Everyone',
    anonymous: 'Anyone with the link',
    organization: 'People with an organization link',
    users: 'Specific recipients',
    existingaccess: 'Existing access',
    externalparticipant: 'External participant',
    sharepointgroup: 'SharePoint group',
    group: 'Directory group',
    guest: 'Guest',
    user: 'Individual',
    application: 'Application'
  };
  const audience = r => {
    const key = (r.LinkScope || r.PrincipalType || '').toLowerCase();
    return Object.hasOwn(roleNames, key) ? roleNames[key] : r.PrincipalType || 'Unresolved audience';
  };
  const strong = role => /^(edit|write|contribute|contributor|owner|full ?control)$/i.test(role);
  const broad = r => /^(EEEU|Everyone|Everyone except external users)$/i.test(r.PrincipalType);
  const links = r => /^(anonymous|anyone)$/i.test(r.LinkScope);
  const issues = {
    wide: ['Broad edit permission', 'Confirm that the intended group can still edit. Narrow the broad assignment at its granting scope, preserving approved access.', 'Recheck the scope, parent groups and independent links. Confirm an approved editor still works and an unrelated test user cannot edit.'],
    anyone: ['Anyone links need review', 'Identify the linked items and expiry. Confirm the intended recipients before replacing unnecessary anonymous links with named access.', 'Recheck each link and any independent grants. Confirm intended recipients can still open the items.'],
    overlap: ['Check for sensitive sharing', 'The label and sharing counts could concern different items. Match individual item IDs and confirm the approved audience before changing access.', 'Reinspect matching items and confirm the remaining grants and link settings.'],
    broad: ['Confirm the intended internal audience', 'Check whether the owner intended organization-wide access. Keep approved publishing access and narrow unexpected assignments at their source.', 'Compare read and edit audiences separately and record when the owner will review them again.'],
    external: ['Review external access', 'Confirm current sponsorship and business need. Check guest membership, shared channels and direct assignments separately before removing access.', 'Recheck each path and verify active partners retain only the access they need.'],
    links: ['Review organization links', 'Check recipients, redemption and expiry on each reported link. Replace unnecessary broad links with named access.', 'Verify remaining links and direct grants using current evidence.'],
    activity: ['Check recent sharing', 'Use a current permission snapshot or inspect the affected sites. Recent sharing events cannot establish that a link still works.', 'Match the relevant grants and confirm their current audience.'],
    complex: ['Review unique permissions', 'Inspect unexpected breaks in inheritance with the site owner. Preserve intentional exceptions.', 'Compare each affected scope with its parent before restoring inheritance.'],
    backup: ['Confirm a backup owner', 'Ask the responsible administrator and business lead to nominate an additional enabled owner before the current owner leaves.', 'Recheck the dated owner list and confirm both owners can administer the workspace.'],
    ownerGap: ['Verify who is responsible', 'Request the current owner roster and account state. Use Teams for channel owners, the Microsoft 365 group for a connected site, and SharePoint for site admins.', 'Match site and owner IDs, confirm the appropriate owner role and check the complete list.'],
    membership: ['Trace unresolved membership', 'Ask the group owner for a dated direct membership export for the missing branch. Check nested groups and separate grants.', 'Repeat the same selection and compare the subject, groups, scope and role.'],
    owner: ['Confirm site ownership', 'Ask the SharePoint administrator to confirm an active business owner and backup. A missing drive owner alone is inconclusive.', 'Record the accountable owner from a current group or site administration view.'],
    stale: ['Check whether the site is still needed', 'Ask the owner to confirm current use, partner access and retention requirements before considering archive.', 'Verify the business decision and inspect any retained guest or broad grants.'],
    gap: ['Collect permission evidence', 'Supply a current site permissions report or run a targeted read on this site. Inventory alone cannot establish access.', 'Verify the site ID, observation date and which libraries were included.'],
    outside: ['Open the extra review file', 'The permissions were read, but the records did not fit in this report. Open the private file named in the coverage note, or review this site on its own.', 'Filter the file by this site ID and check who has access.'],
    verify: ['Verify the source records', 'Check the original dates, roles and filters. Ask the owner for a fresh export of the same scope.', 'Compare the item, recipient and active permissions before deciding what to change.'],
    limited: ['Confirm the inspection scope', 'Review additional libraries and membership where access was limited. A targeted read can show only permissions visible to the caller.', 'Check unresolved groups, independent grants and excluded scopes before clearing the site.'],
    review: ['Confirm access with the owner', 'Compare the recorded permissions with the intended audience and document any approved exceptions.', 'Confirm source coverage, current roles and any additional access paths.']
  };
  const counts = {
    AnyoneLinks: 'Anyone links',
    OrganizationLinks: 'organization links',
    GuestPermissions: 'guest permissions',
    ExternalPermissions: 'external participant permissions',
    EeeuPermissions: 'EEEU grants',
    EveryonePermissions: 'Everyone grants',
    UniqueItems: 'items with unique permissions',
    UserCount: 'users with access',
    LabelCount: 'labelled files',
    ActivityCount: 'reported sharing events'
  };
  const isOutside = row => row.Source === 'Report limit';
  const stamp = row => Date.parse(dates(row));
  function verification(row, asOf) {
    const at = stamp(row);
    if (!Number.isFinite(at)) return 'Evidence date unknown.';
    if (!Number.isFinite(asOf) || at > asOf) return 'Evidence date could not be verified against the assessment.';
    if (asOf - at > 30 * 86400000 || /\bstale\b/i.test(row.Reason)) return 'Evidence was over 30 days old at assessment.';
    if (yes(row.Capped) || /^(Capped|Partial|Failed|Skipped)$/i.test(row.Status)) return 'Source coverage is limited.';
    if (row.ExpiresUtc && !(Date.parse(row.ExpiresUtc) > asOf)) return 'The assignment expired or its expiry needs verification.';
    if (broad(row) && !strong(row.Role) && !/^(read|view|viewer|view only|read only|restricted read)$/i.test(row.Role)) return 'Verify the broad assignment’s permission level.';
    return '';
  }
  function dateLabel(rows) {
    const labels = new Set(rows.map(row => Number.isFinite(stamp(row)) ? (row.ObservedAtUtc ? 'Observed ' : row.GeneratedUtc ? 'Generated ' : 'Refreshed ') + dates(row).slice(0, 10) : 'Date unknown'));
    if (!labels.size) return 'Date unknown';
    return labels.size > 3 ? 'Multiple evidence dates' : [...labels].sort().join(' · ');
  }
  // Unknown dates cannot establish order. Keep those rows available for verification.
  function latest(rows) {
    const newest = rows.reduce((max, r) => stamp(r) > max ? stamp(r) : max, -Infinity);
    return rows.filter(r => !Number.isFinite(stamp(r)) || stamp(r) === newest);
  }
  function consensus(rows, fields) {
    const result = {};
    const conflicts = [];
    for (const key of fields) {
      const values = new Set(rows.map(r => r[key]));
      if (values.size > 1) conflicts.push(key);else if (rows.length) result[key] = rows[0][key];
    }
    if (conflicts.length) for (const r of rows) r.verification = 'Conflicting ' + r.Kind.toLowerCase() + ' records. Check ' + conflicts.join(', ') + '.';
    return result;
  }
  function currentGrants(records) {
    const groups = new Map();
    for (const r of records) {
      // Role and link audience can change on one route. Separate simultaneous
      // roles only after selecting the newest evidence for that route.
      const comparable = r.ScopeId && (r.GrantId || r.PrincipalId || broad(r)) && (r.Inheritance !== 'Indirect' || r.ParentId);
      const key = comparable ? JSON.stringify([r.ReportType || r.Source, r.Filters, r.WebId, r.LibraryId, r.ScopeId, r.GrantId, r.PrincipalId, r.PrincipalType, r.ParentId, r.Inheritance]) : r.ref.sourceId + '-' + r.ref.ordinal;
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(r);
    }
    const routes = [];
    for (const group of groups.values()) {
      const seen = new Set();
      for (const row of latest(group)) {
        const key = JSON.stringify([dates(row), row.Role, row.LinkScope, row.LinkType, row.ExpiresUtc, row.verification]);
        if (!seen.has(key)) routes.push(row);
        seen.add(key);
      }
    }
    return routes;
  }
  function analyze(site, config, days, asOf, budget) {
    const rows = site.rows;
    const evidence = rows.filter(r => r.Kind !== 'Change' && r.Kind !== 'Coverage');
    const inventory = rows.find(r => r.Kind === 'Inventory');
    for (const row of evidence) if (row !== inventory) row.verification = verification(row, asOf);
    const snapshots = latest(evidence.filter(r => r.Kind === 'Snapshot'));
    const policies = latest(evidence.filter(r => r.Kind === 'Policy'));
    const snapshot = consensus(snapshots, [...Object.keys(counts), 'SitePrivacy', 'SiteSensitivity']);
    const recordedPolicy = consensus(policies, ['SharingCapability', 'DefaultLinkType', 'RestrictedContentDiscovery', 'RestrictedAccessControl', 'SitePrivacy', 'SiteSensitivity', 'SiteKind', 'GroupId', 'DefaultLinkPermission', 'MembersCanShare', 'DomainRestriction', 'GuestExpiryDays', 'OverrideGuestExpiry', 'LinkExpiryDays', 'OverrideLinkExpiry', 'RestrictedSharePointSearch', 'DlpMode', 'DlpScope', 'ArchiveStatus', 'LockState']);
    const policy = policies.some(r => r.verification) ? {} : recordedPolicy;
    const routes = SpoAccess.collapse(currentGrants(evidence.filter(r => r.Kind === 'Grant')));
    const access = SpoAccess.resolve(evidence, inventory, policy, routes, budget);
    const owners = access.owners;
    // A site can be fully read and still have records in a private extra file.
    const coverage = rows.filter(r => r.Kind === 'Coverage').sort((a, b) => isOutside(b) - isOutside(a));
    const outside = coverage.some(isOutside);
    const changes = rows.filter(r => r.Kind === 'Change');
    const principals = evidence.filter(r => r.Kind === 'Principal');
    const detail = routes.length > 0;
    const known = !!(snapshots.length || detail || principals.length);
    const flags = Object.fromEntries(Object.keys(counts).map(k => [k, count(snapshot[k])]));
    // Label filters and time windows can overlap. Retain each source separately.
    const labels = evidence.filter(r => r.Kind === 'Label');
    const activities = evidence.filter(r => r.Kind === 'Activity');
    flags.LabelCount = labels.length === 1 ? count(labels[0].LabelCount) : null;
    flags.ActivityCount = activities.length === 1 ? count(activities[0].ActivityCount) : null;
    const get = key => policy[key] || snapshot[key] || inventory?.[key] || evidence.find(r => !r.verification && r[key])?.[key] || '';
    const title = get('SiteName') || get('SiteUrl').split(/[?#]/)[0].split('/').filter(Boolean).pop() || site.id;
    const reportedOwner = inventory?.OwnerStatus === 'Reported' ? inventory.OwnerDisplayName : '';
    const owner = owners.contact || '';
    const settings = SpoSharing.site(config, policy.SharingCapability, policy.DefaultLinkType);
    const reason = [];
    function add(code, lane, why, records) {
      const evidence = [...new Set(records)];
      const datesSeen = new Set(evidence.map(dates));
      reason.push({
        code,
        lane,
        why,
        title: issues[code][0],
        task: issues[code][1],
        verify: issues[code][2],
        evidence,
        dateLabel: dateLabel(evidence),
        date: datesSeen.size === 1 && Number.isFinite(stamp(evidence[0])) ? dates(evidence[0]) : ''
      });
    }
    const selected = [...snapshots, ...policies, ...routes, ...principals, ...labels, ...activities];
    const verify = selected.filter(r => r.verification);
    const current = records => records.filter(r => !r.verification);
    const reported = (...fields) => fields.some(k => flags[k] > 0) ? snapshots : [];
    const wide = routes.filter(r => !r.verification && broad(r) && strong(r.Role));
    const broadRead = [...reported('EeeuPermissions', 'EveryonePermissions'), ...routes.filter(broad)];
    const anonymous = [...reported('AnyoneLinks'), ...routes.filter(links)];
    const external = [...reported('GuestPermissions', 'ExternalPermissions'), ...routes.filter(r => /guest|external ?participant/i.test(r.PrincipalType)), ...access.paths.filter(p => p.guest || p.external).flatMap(p => p.evidence)];
    const organization = [...reported('OrganizationLinks'), ...routes.filter(r => /^organization$/i.test(r.LinkScope))];
    const sharing = [...external, ...anonymous, ...broadRead, ...organization];
    const labelled = labels.filter(r => count(r.LabelCount) > 0);
    const addCurrent = (code, why, records) => {
      const ready = current(records);
      if (ready.length) add(code, 1, why, ready);
    };
    if (wide.length) add('wide', 0, 'A broad internal write assignment was recorded. Confirm its purpose, even on a private site.', wide);
    if (labelled.length && sharing.length) {
      const verified = current(labelled).length && current(sharing).length;
      const records = [...labelled, ...sharing];
      add('overlap', verified ? 1 : 2, 'Separate site totals may refer to different files. No specific exposure is established.' + (verified ? '' : ' Verify the source dates and scope first.'), verified ? current(records) : records);
    }
    addCurrent('anyone', 'An anonymous link was recorded. Its presence alone does not prove use or current access.', anonymous);
    addCurrent('external', 'A guest or external participant permission was recorded. Permission counts can overlap.', external);
    if (!wide.length) addCurrent('broad', 'A broad internal group has a recorded permission. Published resources may intentionally allow broad Read access.', broadRead);
    addCurrent('links', 'A link audience and the people who redeemed it are different measures.', organization);
    const events = current(activities).filter(r => count(r.ActivityCount) > 0);
    if (events.length) add('activity', 1, 'Events observed in the reporting window are historical evidence.', events);
    if (owners.status === 'NoActiveOwner') add('owner', 1, owners.title + ' in the complete dated roster. Escalate to the ' + (owners.channel ? 'Teams' : 'SharePoint') + ' administrator.', owners.main.records);else if (owners.status === 'SingleOwner') add('backup', 1, 'Only one account in the responsible owner roster was enabled.', owners.main.records);
    if (access.gaps.length) add('membership', 2, access.gaps.slice(0, 3).join(' '), [...routes.filter(SpoAccess.isGroup), ...evidence.filter(r => r.Kind === 'GroupRoster')]);
    const lastUse = Date.parse(inventory?.LastActivityDate);
    const refresh = Date.parse(inventory?.ReportRefreshDate);
    if (/usage/i.test(inventory?.ActivitySource) && refresh - lastUse >= days * 86400000) {
      const usage = {
        ...inventory,
        ObservedAtUtc: '',
        GeneratedUtc: ''
      };
      const warning = verification(usage, asOf);
      if (warning) verify.push({
        ...usage,
        verification: warning
      });else add('stale', 1, 'The reported last activity was at least ' + days + ' days before the usage report date.', [usage]);
    }
    if (verify.length) add('verify', 2, [...new Set(verify.map(r => r.verification))].join(' '), verify);
    if (!known && outside) add('outside', 2, 'Permissions were collected for this site, but none of the records fit in this report.', coverage.filter(isOutside));else if (!known) add('gap', 2, 'Permissions are unverified. This is an evidence gap, not a clean result.', coverage);
    if (flags.UniqueItems) add('complex', 2, 'Unique permissions can reflect deliberate access boundaries.', snapshots);
    if (coverage.length || !snapshots.length && (detail || principals.length)) add('limited', 2, 'The available paths may be incomplete.', [...coverage, ...routes, ...principals]);
    if (!owners.verified && (owners.observed.length || owners.channel || inventory)) {
      add('ownerGap', 2, 'A reported contact alone cannot establish active ownership. Check ' + SpoAccess.roles[owners.primary].toLowerCase() + '.', [...owners.observed, ...coverage, ...(inventory ? [inventory] : [])]);
    }
    if (!reason.length) add('review', 3, 'No priority rule was triggered by the supplied records. Other permissions may exist.', selected);
    reason.sort((a, b) => a.lane - b.lane);
    const tags = [...access.tags, ...new Set([...routes, ...principals].map(audience))];
    if (flags.AnyoneLinks) tags.push('Anyone with the link');
    if (flags.GuestPermissions) tags.push('Guest');
    if (flags.ExternalPermissions) tags.push('External participant');
    if (flags.OrganizationLinks) tags.push('People with an organization link');
    if (flags.EeeuPermissions) tags.push(roleNames.eeeu);
    if (flags.EveryonePermissions) tags.push('Everyone');
    return {
      ...site,
      title,
      owner,
      reportedOwner,
      access,
      policies,
      settings,
      inventory,
      flags,
      policy,
      coverage,
      routes,
      principals,
      labels,
      activities,
      changes,
      reason,
      known,
      detail,
      outside,
      type: policy.SiteKind || get('SiteType'),
      privacy: get('SitePrivacy'),
      label: get('SiteSensitivity'),
      tags: [...new Set(tags)],
      date: reason[0].date,
      dateLabel: reason[0].dateLabel
    };
  }
  function collectionTime(data) {
    // Live reads follow the start time. A later HTML export must not age the evidence.
    const end = data.reportExtras?.schemaVersion === '1.0' && data.reportExtras.run?.collectedAtUtc;
    if (typeof end === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,7})?Z$/.test(end)) {
      const at = Date.parse(end);
      if (Number.isFinite(at) && new Date(at).toISOString().slice(0, 19) === end.slice(0, 19)) return at;
    }
    return Date.parse(data.assessedAt);
  }
  function build(model, days = 180) {
    const tables = sources(model),
      sites = new Map(),
      notes = [];
    let unmatched = 0,
      excluded = 0,
      privacy = null;
    const tenant = model.data.tenant?.[0]?.TenantId;
    for (const {
      src,
      rows
    } of tables) {
      if (!rows) continue;
      rows.forEach((cells, i) => {
        const row = Object.fromEntries(src.headers.map((h, j) => [h, cells[j] || '']).filter(pair => pair[1]));
        row.ref = {
          sourceId: src.sourceId,
          ordinal: i + 1
        };
        if (src.fileName === names[0]) row.Kind = 'Inventory';
        if (row.TenantId && guid(tenant) && tenant.toLowerCase() !== row.TenantId.toLowerCase()) {
          unmatched++;
          return;
        }
        // Read the tenant's report privacy state before concealed rows are set aside.
        if (row.Kind === 'Inventory' && row.UsageNameStatus === 'Concealed') {
          privacy ??= {
            records: count(value(row, 'ConcealedUsageRows')) || 0,
            source: row.InventorySource
          };
        }
        if (yes(row.IsDeleted) || yes(row.IsPersonalSite) || row.Reason === 'PersonalSite' || /onedrive|personal|SPSPERS/i.test([row.Workload, row.SiteType].join(' '))) {
          excluded++;
          return;
        }
        if (row.EvidenceVersion && !['1', '2'].includes(row.EvidenceVersion)) {
          unmatched++;
          return;
        }
        const id = identity(row);
        if ((row.Kind === 'Coverage' || row.Kind === 'Change') && (!id || !row.SiteId)) {
          notes.push(row);
          return;
        }
        if (!id || /concealed|conflict|unknown/i.test(row.IdentityStatus) || !['Inventory', 'Policy', 'Snapshot', 'Label', 'Activity', 'Grant', 'Coverage', 'Principal', 'Change', 'Member', 'GroupRoster', 'Owner', 'OwnerRoster', 'Person', 'Eligibility'].includes(row.Kind)) {
          unmatched++;
          return;
        }
        if (!sites.has(id)) sites.set(id, {
          id,
          rows: []
        });
        sites.get(id).rows.push(row);
      });
    }
    const asOf = collectionTime(model.data);
    const budget = {
      steps: 0
    };
    const list = [...sites.values()].map(s => analyze(s, model.data.sharepointConfig, days, asOf, budget)).sort((a, b) => a.reason[0].lane - b.reason[0].lane || Number(!!b.flags.AnyoneLinks || !!b.flags.GuestPermissions) - Number(!!a.flags.AnyoneLinks || !!a.flags.GuestPermissions) || a.title.localeCompare(b.title) || a.id.localeCompare(b.id));
    return {
      tables,
      sites: list,
      unmatched,
      excluded,
      notes,
      privacy
    };
  }
  return {
    build,
    sources,
    dates,
    audience,
    counts,
    names
  };
})();
function SpoOwnerPanel({
  site,
  navigate
}) {
  const {
    owners
  } = site.access;
  const [limit, more] = useState(6);
  return /*#__PURE__*/React.createElement("details", {
    className: "spo-block spo-owners"
  }, /*#__PURE__*/React.createElement("summary", null, "Ownership · ", owners.title), /*#__PURE__*/React.createElement("p", null, "Responsible role · ", SpoAccess.roles[owners.primary], ". ", owners.channel ? 'Verify membership in Teams for this channel independently of its parent Team.' : ''), site.reportedOwner && /*#__PURE__*/React.createElement("p", null, "Reported contact · ", site.reportedOwner, ". The usage report does not establish current ownership."), [...owners.lists].map(([key, list]) => /*#__PURE__*/React.createElement("div", {
    key: key,
    className: "spo-route"
  }, /*#__PURE__*/React.createElement("b", null, SpoAccess.roles[key] || 'Other role'), " · ", list.complete ? 'Complete dated list' : 'Verification needed', list.head && /*#__PURE__*/React.createElement(React.Fragment, null, " · ", spoDate(list.head), " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row: list.head,
    navigate: navigate
  })), list.entries.slice(0, limit).map((r, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, SpoAccess.label(r), " · ", r.AccountState || 'State unknown', " · ", spoDate(r), ' ', /*#__PURE__*/React.createElement(SpoRecord, {
    row: r,
    navigate: navigate
  }), r.verification && ' · ' + r.verification)), list.entries.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More owners"))), !owners.verified && /*#__PURE__*/React.createElement("p", null, "Confirm the responsible role and current account states with the administrator. An incomplete lookup leaves ownership unknown."), /*#__PURE__*/React.createElement("p", null, "Enabled describes account state. Confirm business responsibility and an alternate owner before changing access."));
}
function SpoReach({
  site,
  navigate,
  query
}) {
  const {
    paths,
    people,
    gaps
  } = site.access;
  const [limit, more] = useState(3);
  if (!paths.length && !gaps.length) return null;
  const text = (query || '').trim().toLowerCase();
  const subset = text ? paths.filter(p => [p.name, p.id, ...p.chain.flatMap(c => [c.id, c.name])].some(v => v.toLowerCase().includes(text))) : [];
  const visible = subset.length ? subset : paths;
  return /*#__PURE__*/React.createElement("div", {
    className: "spo-block spo-reach"
  }, /*#__PURE__*/React.createElement("h3", null, "Who has an assignment"), paths.length > 0 && /*#__PURE__*/React.createElement("p", null, ReportAssessment.count(people.size, 'distinct account'), " · ", ReportAssessment.count(paths.length, 'observed path'), subset.length > 0 ? ' · ' + subset.length + ' matching the search' : '', ". Verify effective access separately."), visible.slice(0, limit).map((p, i) => /*#__PURE__*/React.createElement("div", {
    className: "spo-route",
    key: i
  }, /*#__PURE__*/React.createElement("div", {
    className: "spo-path"
  }, /*#__PURE__*/React.createElement("strong", null, p.name), [...p.chain].reverse().map(g => /*#__PURE__*/React.createElement("span", {
    key: g.id
  }, "→ ", g.name, g.kind === 'DynamicGroup' ? ' (dynamic)' : '')), /*#__PURE__*/React.createElement("b", null, "→ ", p.grant.Role, " · ", p.grant.ScopeType || 'Scope unknown')), /*#__PURE__*/React.createElement("p", null, [SharePointReview.audience(p.user), p.user.AccountState || 'Account state unknown', p.chain.length ? ReportAssessment.count(p.chain.length, 'group step') : p.grant.Inheritance === 'Direct' ? 'Direct assignment' : 'Individual assignment', p.owner ? 'Also on an owner list' : ''].filter(Boolean).join(' · ')), p.allowed && /*#__PURE__*/React.createElement("p", null, p.allowed === 'Ineligible' ? 'The recorded restricted access check blocks this account despite the grant. Confirm policy exceptions.' : p.allowed === 'Eligible' ? 'The account meets the reported group restriction. Verify the grant and other controls.' : 'Restricted access eligibility unknown. Check the allowed groups.'), /*#__PURE__*/React.createElement("details", null, /*#__PURE__*/React.createElement("summary", null, "Trace this path"), /*#__PURE__*/React.createElement("p", null, "Account reference · ", p.id), p.evidence.map((r, j) => /*#__PURE__*/React.createElement("p", {
    key: j
  }, r.Kind, " · ", spoDate(r), " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row: r,
    navigate: navigate
  })))))), visible.length > limit && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => more(limit + 10)
  }, "More people and paths (", visible.length - limit, ")"), gaps.slice(0, 4).map(g => /*#__PURE__*/React.createElement("p", {
    key: g,
    className: "spo-note"
  }, g)), !!gaps.length && /*#__PURE__*/React.createElement("p", null, "Reach is incomplete. Check the group owner’s dated membership export and the remaining direct assignments."));
}
function SpoProtection({
  site,
  model,
  navigate
}) {
  const policy = site.policy;
  const dlp = model.findings.filter(r => /^COPILOT-DLP-001(?:\.|$)/.test(r.checkId) && !r.hidden);
  const term = (override, value) => override === 'False' ? 'Organization default' : !value ? 'Unverified' : value + ' days' + (override === 'True' ? ' · site override' : ' · inheritance unverified');
  return /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("dl", null, Object.entries({
    'Restricted SharePoint Search': policy.RestrictedSharePointSearch,
    'Default permission': policy.DefaultLinkPermission,
    'Member sharing': policy.MembersCanShare,
    'Domain restrictions': policy.DomainRestriction,
    'Guest expiration': term(policy.OverrideGuestExpiry, policy.GuestExpiryDays),
    'Anyone link expiry': term(policy.OverrideLinkExpiry, policy.LinkExpiryDays),
    'Lock state': policy.LockState || site.inventory?.LockState,
    'Archive state': policy.ArchiveStatus || site.inventory?.ArchiveStatus,
    'Purview DLP scope': policy.DlpScope,
    'DLP mode': policy.DlpMode
  }).map(([k, v]) => /*#__PURE__*/React.createElement("div", {
    key: k
  }, /*#__PURE__*/React.createElement("dt", null, k), /*#__PURE__*/React.createElement("dd", null, v || 'Unverified')))), site.policies.map((r, i) => /*#__PURE__*/React.createElement("p", {
    key: i
  }, r.Source || 'Site policy', " · ", spoDate(r), " · ", /*#__PURE__*/React.createElement(SpoRecord, {
    row: r,
    navigate: navigate
  }), r.verification && ' · ' + r.verification)), policy.DlpMode === 'Simulation' && /*#__PURE__*/React.createElement("p", null, "Simulation records possible matches. It does not enforce a block."), policy.DlpScope === 'Excluded' && /*#__PURE__*/React.createElement("p", null, "This site is excluded from the reported policy. Check for other applicable policies."), !!dlp.length && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => ReportAssessment.explore(navigate, dlp, 'Copilot DLP')
  }, "Inspect the tenant Copilot DLP check →"), /*#__PURE__*/React.createElement("p", null, "Check the site in SharePoint administration, then verify included locations, exceptions, mode and the specific file label in Purview. A site label or tenant policy cannot establish item-level protection."), /*#__PURE__*/React.createElement("p", null, "Verify the search allowlist, prior interactions and access exceptions. Search restrictions are temporary discovery controls and do not revoke permissions."));
}
function SpoPilot({
  model,
  route,
  update
}) {
  const [input, setInput] = useState('');
  const [message, tell] = useState('');
  async function scope() {
    const ids = [...new Set(input.toLowerCase().trim().split(/[\s,;]+/).filter(Boolean))];
    const tenant = model.data.tenant?.[0]?.TenantId?.toLowerCase();
    const guid = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/;
    if (!ids.length || ids.length > 100 || ids.some(id => !guid.test(id))) {
      tell('Enter 1–100 site collection or directory object GUIDs.');
      return;
    }
    const keys = new Set(ids);
    try {
      // A group can be granted access as a whole or through its owners only.
      if (guid.test(tenant)) for (const id of ids.flatMap(id => [id, id + '|owners'])) {
        const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(tenant + '|directory|' + id));
        keys.add(Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, '0')).join(''));
      }
      const matches = model.data.tenant?.[0]?.TenantId && guid.test(tenant);
      tell(matches ? 'Only observed IDs can match. Check gaps for unevaluated sites.' : 'Tenant GUID unavailable. Only exact site and source IDs can match.');
      update({
        spoPilot: [...keys],
        spoSite: ''
      });
    } catch {
      tell('Directory ID matching is unavailable in this browser. Search using the private account reference.');
    }
  }
  return /*#__PURE__*/React.createElement("details", {
    className: "spo-pilot"
  }, /*#__PURE__*/React.createElement("summary", null, "Pilot scope", route.spoPilot?.length ? ' · filtered' : ''), /*#__PURE__*/React.createElement("label", null, "Site collection, user or group IDs", /*#__PURE__*/React.createElement("input", {
    value: input,
    onChange: e => setInput(e.target.value),
    placeholder: "Paste up to 100 GUIDs"
  })), /*#__PURE__*/React.createElement("div", {
    className: "flex"
  }, /*#__PURE__*/React.createElement("button", {
    className: "btn",
    onClick: scope
  }, "Apply pilot scope"), /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => {
      setInput('');
      tell('');
      update({
        spoPilot: [],
        spoSite: ''
      });
    }
  }, "Clear pilot")), /*#__PURE__*/React.createElement("p", {
    role: "status"
  }, message), /*#__PURE__*/React.createElement("p", null, "Only matching observations are shown. A missing match can mean the account, group or site was never evaluated. No tenant requests are made."));
}

// https://learn.microsoft.com/en-us/sharepoint/external-sharing-overview
// https://learn.microsoft.com/en-us/sharepoint/shareable-links-anyone-specific-people-organization
// https://learn.microsoft.com/en-us/sharepoint/change-external-sharing-site
const SpoSharing = (() => {
  const limits = 'The more restrictive of the organization and site settings limits external sharing. The default link choice does not establish who has access.';
  const guidance = 'Anyone links can be forwarded and opened without signing in. Organization links work for signed-in members and Microsoft 365 can redeem them automatically for recipients. Creating either kind of link alone does not make an item searchable for everyone or prove that Copilot returned it. Check separate grants and inherited permissions.';
  // Ordered by audience, never by the underlying enum number.
  const levels = [['Only people in your organization', 'disabled', 'disabled (no external sharing)'], ['Existing guests', 'existingExternalUserSharingOnly', 'existing external users only', 'existing guests only'], ['New and existing guests', 'externalUserSharingOnly', 'external users only (require sign-in)'], ['Anyone', 'externalUserAndGuestSharing', 'external users and guests (anyone with link)']];
  const key = value => String(value ?? '').trim().toLowerCase();
  const rank = value => levels.findIndex(names => names.some(n => key(n) === key(value)));
  function site(config, configured, link) {
    const organization = config?.SharingLevel;
    const tenantRank = rank(organization),
      siteRank = rank(configured);
    const type = key(link);
    return {
      organization: levels[tenantRank]?.[0] || organization || 'Unknown',
      configured: levels[siteRank]?.[0] || configured || 'Unknown',
      effective: levels[Math.min(tenantRank, siteRank)]?.[0] || 'Unknown',
      defaultLink: ['none', 'inherit'].includes(type) ? config?.DefaultLinkType ? config.DefaultLinkType + ' (organization default)' : 'Unknown' : link || 'Unknown'
    };
  }
  function link(scope, policy, {
    expired,
    revoked,
    directGrant
  } = {}) {
    const audience = key(scope);
    let detail = 'Verify the link audience and permissions.';
    if (revoked === true) detail = 'The link was revoked.';else if (expired === true) detail = 'The link has expired.';else if (['anonymous', 'anyone'].includes(audience)) {
      const limit = rank(policy?.effective);
      detail = limit >= 0 && limit < 3 ? 'Anyone links are blocked under the current limits. A suspended link may work again if sharing resumes. Check expiry and revocation before relaxing limits.' : 'Anyone receiving an active link can open it without signing in. Check whether the link is still usable.';
    } else if (audience === 'organization') detail = 'A signed-in member can redeem the link. Microsoft 365 may do this automatically for a recipient. Guests cannot use this link.';else if (audience === 'users') detail = 'Only named recipients can use this link after authentication.';else if (audience === 'existingaccess') detail = 'This link provides no additional access.';
    return detail + (directGrant === true ? ' Removing the link leaves the separate direct grant in place.' : '');
  }
  return {
    site,
    link,
    limits,
    guidance
  };
})();

// Whether the features in the tenant's licenses are in use (#1395). How well a feature is
// configured is a separate question, and Findings answers it.
const ReportValue = (() => {
  const results = [{
    id: 'In use',
    icon: 'checkCircle',
    tone: 'good'
  }, {
    id: 'Partly set up',
    icon: 'partial',
    tone: 'warn'
  }, {
    id: 'Not in use',
    icon: 'ban',
    tone: 'review'
  }, {
    id: 'Not verified',
    icon: 'verify',
    tone: 'muted'
  }];
  const efforts = {
    'Quick Win': 'Low effort',
    Medium: 'Medium effort',
    Strategic: 'Larger project'
  };
  const list = value => Array.isArray(value) ? value.filter(item => item && typeof item === 'object') : [];
  const rank = feature => Object.keys(efforts).indexOf(feature.effort) + (feature.needsFirst?.length ? .5 : 0);
  function read(model) {
    const value = model.data.valueOpportunity;
    const features = list(value?.features),
      notLicensed = list(value?.notLicensed);
    if (!features.length && !notLicensed.length) return null;
    return {
      licensesRead: value.licensesRead !== false,
      features,
      notLicensed,
      counts: results.map(result => ({
        ...result,
        count: features.filter(f => f.result === result.id).length
      })),
      // Lowest effort first. A feature that waits for another one follows those that don't.
      start: features.filter(f => f.result === 'Not in use').sort((a, b) => rank(a) - rank(b))
    };
  }
  return {
    read,
    results,
    efforts,
    startCount: 6
  };
})();
function ValueResult({
  result
}) {
  const {
    icon,
    tone
  } = ReportValue.results.find(item => item.id === result) || ReportValue.results[3];
  return /*#__PURE__*/React.createElement("span", {
    className: "value-result",
    "data-tone": tone
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: icon,
    size: 16
  }), result);
}

// The checks or the collected file that decided the result.
function ValueEvidence({
  feature,
  model,
  navigate,
  openFinding
}) {
  const ids = model.findings.filter(row => feature.checks?.includes(ptBaseId(row.checkId))).map(row => row.instanceId);
  const src = feature.source && ReportAssessment.sources(model).find(item => item.fileName === feature.source && item.state !== 'Blocked');
  return /*#__PURE__*/React.createElement(React.Fragment, null, src && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('assessment', {
      tab: 'sources',
      sourceId: src.sourceId
    })
  }, "View source", /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " for ", feature.name)), ids.length > 0 && /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => openFinding(ids[0], 'finding', ids)
  }, ids.length === 1 ? 'Open check' : 'Open ' + ids.length + ' checks', /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " for ", feature.name)));
}
const ValueLearn = ({
  feature
}) => /^https:\/\/learn\.microsoft\.com\//.test(feature.learnUrl) && /*#__PURE__*/React.createElement("a", {
  className: "shell-link",
  href: feature.learnUrl,
  target: "_blank",
  rel: "noreferrer"
}, "Microsoft Learn", /*#__PURE__*/React.createElement("span", {
  className: "sr"
}, " about ", feature.name));
function ValueOpportunityPage(props) {
  const {
    model
  } = props;
  const {
    licensesRead,
    features,
    notLicensed,
    counts,
    start
  } = ReportValue.read(model);
  const {
    seats,
    subscriptions,
    usage
  } = ReportSeats.read(model);
  const unverified = counts[3].count;
  const verified = features.length - unverified;
  const allTitle = licensesRead ? 'All licensed features' : 'All features';
  return /*#__PURE__*/React.createElement("section", {
    className: "assess value",
    "aria-label": "Value Opportunity"
  }, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("h1", null, "Value Opportunity"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Which security and compliance features in your licenses are in use. How well a feature is configured is on Findings.")), !licensesRead && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    role: "note"
  }, "The licenses could not be read. This list can include features that you don't own, and a feature that is not in use shows as Not verified."), /*#__PURE__*/React.createElement("section", {
    className: "card",
    "aria-label": "Licensed features by result"
  }, /*#__PURE__*/React.createElement("dl", {
    className: "value-counts"
  }, counts.map(({
    id,
    tone,
    count
  }) => /*#__PURE__*/React.createElement("div", {
    key: id,
    "data-tone": tone
  }, /*#__PURE__*/React.createElement("dt", null, id), /*#__PURE__*/React.createElement("dd", null, count)))), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, features.length, " ", features.length === 1 ? 'feature' : 'features', " ", licensesRead ? 'in your licenses' : 'checked', ".", licensesRead && unverified > verified && ' Most could not be verified, because this run did not collect the data that shows it. A run with -Comprehensive collects it.')), /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "value-start"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "value-start"
  }, "Start here"), start.length ? /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Your licenses include these, and they are not in use. The ones that take the least effort come first.", start.length > ReportValue.startCount && ' These are ' + ReportValue.startCount + ' of ' + start.length + '. The others are in the table below.'), /*#__PURE__*/React.createElement("ol", {
    className: "value-start"
  }, start.slice(0, ReportValue.startCount).map(feature => /*#__PURE__*/React.createElement("li", {
    className: "card",
    key: feature.id
  }, /*#__PURE__*/React.createElement("div", {
    className: "value-title"
  }, /*#__PURE__*/React.createElement("h3", null, feature.name), /*#__PURE__*/React.createElement("span", null, ReportValue.efforts[feature.effort])), /*#__PURE__*/React.createElement("p", null, feature.description), /*#__PURE__*/React.createElement("dl", null, /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "What was found"), /*#__PURE__*/React.createElement("dd", null, feature.evidence)), feature.products?.length > 0 && /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Included in"), /*#__PURE__*/React.createElement("dd", null, feature.products.join(', '))), feature.needsFirst?.length > 0 && /*#__PURE__*/React.createElement("div", null, /*#__PURE__*/React.createElement("dt", null, "Set up first"), /*#__PURE__*/React.createElement("dd", null, feature.needsFirst.join(', ')))), /*#__PURE__*/React.createElement("div", {
    className: "value-links"
  }, /*#__PURE__*/React.createElement(ValueEvidence, {
    ...props,
    feature: feature
  }), /*#__PURE__*/React.createElement(ValueLearn, {
    feature: feature
  })))))) : /*#__PURE__*/React.createElement("p", null, !licensesRead ? 'This list needs the licenses, which could not be read.' : verified ? 'Every licensed feature that could be verified is in use or partly set up.' : 'No licensed feature could be verified in this run.')), seats && /*#__PURE__*/React.createElement(ValueSeats, {
    ...props,
    seats: seats
  }), subscriptions.length > 0 && /*#__PURE__*/React.createElement(ValueSubscriptions, {
    subscriptions: subscriptions
  }), usage && /*#__PURE__*/React.createElement(ValueUsage, {
    usage: usage
  }), features.length > 0 && /*#__PURE__*/React.createElement("section", null, /*#__PURE__*/React.createElement("h2", {
    id: "value-all"
  }, allTitle), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table value-table",
    role: "region",
    tabIndex: 0,
    "aria-label": allTitle
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, ['Feature', 'Result', 'What was found', 'Included in', 'Effort'].map(label => /*#__PURE__*/React.createElement("th", {
    key: label,
    scope: "col"
  }, label)))), [...new Set(features.map(f => f.category))].map(category => /*#__PURE__*/React.createElement("tbody", {
    key: category
  }, /*#__PURE__*/React.createElement("tr", {
    className: "value-area"
  }, /*#__PURE__*/React.createElement("th", {
    scope: "rowgroup",
    colSpan: 5
  }, category)), features.filter(f => f.category === category).map(feature => /*#__PURE__*/React.createElement("tr", {
    key: feature.id
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, feature.name), /*#__PURE__*/React.createElement("td", null, /*#__PURE__*/React.createElement(ValueResult, {
    result: feature.result
  })), /*#__PURE__*/React.createElement("td", null, feature.evidence, /*#__PURE__*/React.createElement("div", {
    className: "value-links"
  }, /*#__PURE__*/React.createElement(ValueEvidence, {
    ...props,
    feature: feature
  }))), /*#__PURE__*/React.createElement("td", null, feature.products?.join(', ') || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—"), feature.trial && /*#__PURE__*/React.createElement("div", {
    className: "value-trial-note"
  }, "Trial only: ", ReportSeats.day(feature.trial.date) ? 'ends on ' + ReportSeats.day(feature.trial.date) : 'no end date given')), /*#__PURE__*/React.createElement("td", null, ReportValue.efforts[feature.effort]?.replace(' effort', '') || /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—"))))))))), notLicensed.length > 0 && /*#__PURE__*/React.createElement("details", {
    className: "card value-more"
  }, /*#__PURE__*/React.createElement("summary", null, "Needs another license (", notLicensed.length, ")"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "These features are not in your licenses. The list is for reference and is not a recommendation to buy."), /*#__PURE__*/React.createElement("dl", null, notLicensed.map(feature => /*#__PURE__*/React.createElement("div", {
    key: feature.id
  }, /*#__PURE__*/React.createElement("dt", null, feature.name), /*#__PURE__*/React.createElement("dd", null, feature.description, " ", /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Included in ", feature.licenseName, "."), " ", /*#__PURE__*/React.createElement(ValueLearn, {
    feature: feature
  })))))));
}
reportViews['value-opportunity'] = ValueOpportunityPage;

// What the licenses cost attention for: seats that nobody uses, dates that come up and
// services with few active users (#1396 to #1398). Counts only. The accounts are in Inventory.
const ReportSeats = (() => {
  const list = value => Array.isArray(value) ? value.filter(item => item && typeof item === 'object') : [];
  const amount = value => Number.isFinite(value) ? value : 0;
  const day = value => /^\d{4}-\d\d-\d\d$/.test(value || '') ? new Date(value + 'T00:00:00Z').toLocaleDateString('en', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
    timeZone: 'UTC'
  }) : '';
  // An account can have more than one reason, so the reasons are not added up to a total.
  const review = product => amount(product.unassigned) + amount(product.disabled?.length) + amount(product.inactive?.length) + list(product.included).reduce((sum, item) => sum + amount(item.accounts?.length), 0);
  function read(model) {
    const value = model.data.valueOpportunity || {},
      seats = value.seats;
    const products = list(seats?.products).sort((a, b) => review(b) - review(a) || a.name.localeCompare(b.name));
    const usage = list(value.usage);
    return {
      seats: seats && (products.length || seats.leftOut?.length) ? {
        ...seats,
        products,
        leftOut: seats.leftOut || []
      } : null,
      subscriptions: list(value.subscriptions),
      usage: usage.length ? {
        rows: usage.filter(row => row.status === 'Read'),
        refused: usage.find(row => row.status !== 'Read')?.status
      } : null
    };
  }
  // Graph gives the date of the next state and not whether the subscription renews by itself.
  // In the grace period it can still be the date on which the subscription expired.
  function next({
    status,
    trial,
    days
  }) {
    const past = Number.isFinite(days) && days < 0;
    if (status === 'Warning') return (trial ? 'Trial is over' : 'Expired') + (past ? ', still works for now' : ', stops working');
    if (status === 'Suspended') return past ? 'Stopped working' : 'Stopped working, data is deleted';
    if (status === 'LockedOut') return 'Locked by Microsoft';
    return trial ? 'Trial ends' : 'Renews or ends';
  }
  const away = days => !Number.isFinite(days) ? '' : days === 0 ? 'today' : days < 0 ? -days + (days === -1 ? ' day ago' : ' days ago') : 'in ' + days + (days === 1 ? ' day' : ' days');
  return {
    read,
    review,
    next,
    away,
    day
  };
})();

// A number that opens its accounts in Inventory, or only the number when the report does not hold them.
function SeatAccounts({
  accounts,
  title,
  model,
  navigate
}) {
  const count = accounts?.length || 0;
  if (!count) return /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "0");
  if (!reportSections(model).inventory.some(({
    set
  }) => set.id === 'users')) return count.toLocaleString();
  return /*#__PURE__*/React.createElement("button", {
    className: "shell-link",
    onClick: () => navigate('inventory', {
      tab: 'users',
      focus: {
        ordinals: accounts,
        title,
        from: 'From Value Opportunity'
      }
    })
  }, count.toLocaleString(), /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " accounts: ", title));
}
function ValueSeats({
  seats,
  model,
  navigate
}) {
  const {
    products,
    leftOut,
    accountsRead,
    signInRead,
    inactiveDays
  } = seats;
  const account = {
    model,
    navigate
  };
  return /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "value-seats"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "value-seats"
  }, "Seats to review"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Paid seats that may not be needed. Look at each one before you remove it: a shared mailbox, a service account or someone on leave can need its license. An account can count in more than one column.", accountsRead && signInRead && /^https:\/\/learn\.microsoft\.com\//.test(seats.learnUrl) && /*#__PURE__*/React.createElement(React.Fragment, null, " Microsoft suggests a limit of 90 to 180 days for ", /*#__PURE__*/React.createElement("a", {
    className: "shell-link",
    href: seats.learnUrl,
    target: "_blank",
    rel: "noreferrer"
  }, "inactive accounts"), ".")), !accountsRead && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    role: "note"
  }, "This run did not collect the accounts, so only seats that are not assigned are shown. A run with -Comprehensive collects them."), accountsRead && !signInRead && /*#__PURE__*/React.createElement("p", {
    className: "shell-warning",
    role: "note"
  }, "Inactive accounts were not checked, because the sign-in dates could not be read. They need Microsoft Entra ID P1 and the AuditLog.Read.All permission."), products.length > 0 ? /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table seat-table",
    role: "region",
    tabIndex: 0,
    "aria-label": "Seats to review"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Product"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Seats"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Not assigned"), accountsRead && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "On disabled accounts"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "No sign-in for ", inactiveDays, " days"), /*#__PURE__*/React.createElement("th", {
    scope: "col"
  }, "Included in another product of the account")))), /*#__PURE__*/React.createElement("tbody", null, products.map(product => /*#__PURE__*/React.createElement("tr", {
    key: product.name
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, product.name), /*#__PURE__*/React.createElement("td", null, product.seats.toLocaleString()), /*#__PURE__*/React.createElement("td", null, product.unassigned ? product.unassigned.toLocaleString() : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "0"), product.assigned > product.seats && /*#__PURE__*/React.createElement("div", {
    className: "muted"
  }, (product.assigned - product.seats).toLocaleString(), " more assigned than seats")), accountsRead && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("td", null, /*#__PURE__*/React.createElement(SeatAccounts, {
    accounts: product.disabled,
    title: 'Disabled accounts with ' + product.name,
    ...account
  })), /*#__PURE__*/React.createElement("td", null, signInRead ? /*#__PURE__*/React.createElement(SeatAccounts, {
    accounts: product.inactive,
    title: 'No sign-in for ' + inactiveDays + ' days, with ' + product.name,
    ...account
  }) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "Not checked")), /*#__PURE__*/React.createElement("td", null, product.included?.length ? product.included.map(item => /*#__PURE__*/React.createElement("div", {
    key: item.by
  }, /*#__PURE__*/React.createElement(SeatAccounts, {
    accounts: item.accounts,
    title: product.name + ' next to ' + item.by,
    ...account
  }), " also ", item.accounts.length === 1 ? 'has' : 'have', " ", item.by)) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "0")))))))) : /*#__PURE__*/React.createElement("p", null, "There are no paid seats in this tenant."), leftOut.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Free, trial and self-service products and tenant capacity are left out: ", leftOut.join(', '), "."), seats.suspended?.length > 0 && /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Assigned, but every seat is suspended, so the license gives nothing: ", seats.suspended.join(', '), "."));
}
function ValueSubscriptions({
  subscriptions
}) {
  return /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "value-dates"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "value-dates"
  }, "Renewal and end dates"), /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "Microsoft gives the date on which each subscription moves on unless it is renewed. It does not say which ones renew by themselves."), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table",
    role: "region",
    tabIndex: 0,
    "aria-label": "Renewal and end dates"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, ['Product', 'Seats', 'What happens', 'Date'].map(label => /*#__PURE__*/React.createElement("th", {
    key: label,
    scope: "col"
  }, label)))), /*#__PURE__*/React.createElement("tbody", null, subscriptions.map((item, i) => /*#__PURE__*/React.createElement("tr", {
    key: i
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, item.name, item.trial && /*#__PURE__*/React.createElement(React.Fragment, null, " ", /*#__PURE__*/React.createElement("span", {
    className: "value-trial"
  }, "Trial"))), /*#__PURE__*/React.createElement("td", null, item.seats.toLocaleString()), /*#__PURE__*/React.createElement("td", null, ReportSeats.next(item)), /*#__PURE__*/React.createElement("td", null, ReportSeats.day(item.date) ? /*#__PURE__*/React.createElement(React.Fragment, null, ReportSeats.day(item.date), " ", /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "(", ReportSeats.away(item.days), ")")) : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "No date given"))))))));
}
function ValueUsage({
  usage
}) {
  const {
    rows,
    refused
  } = usage;
  const periods = [...new Set(rows.map(row => row.area))].map(area => {
    const row = rows.find(item => item.area === area);
    return area + ': ' + row.periodDays + ' days until ' + ReportSeats.day(row.refreshDate);
  });
  return /*#__PURE__*/React.createElement("section", {
    "aria-labelledby": "value-usage"
  }, /*#__PURE__*/React.createElement("h2", {
    id: "value-usage"
  }, "Active users"), refused && !rows.length ? /*#__PURE__*/React.createElement("p", null, refused, ". Microsoft offers these counts in the global cloud only.") : /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("p", {
    className: "assess-note"
  }, "How many people used each service. The number of users is Microsoft's own count and can differ from the licenses in this tenant. ", periods.join('. '), "."), /*#__PURE__*/React.createElement(TableWrap, {
    className: "assess-table",
    role: "region",
    tabIndex: 0,
    "aria-label": "Active users"
  }, /*#__PURE__*/React.createElement("table", null, /*#__PURE__*/React.createElement("thead", null, /*#__PURE__*/React.createElement("tr", null, ['Service', 'Users', 'Active users', 'Share'].map(label => /*#__PURE__*/React.createElement("th", {
    key: label,
    scope: "col"
  }, label)))), [...new Set(rows.map(row => row.area))].map(area => /*#__PURE__*/React.createElement("tbody", {
    key: area
  }, /*#__PURE__*/React.createElement("tr", {
    className: "value-area"
  }, /*#__PURE__*/React.createElement("th", {
    scope: "rowgroup",
    colSpan: 4
  }, area)), rows.filter(row => row.area === area).map(row => /*#__PURE__*/React.createElement("tr", {
    key: row.service
  }, /*#__PURE__*/React.createElement("th", {
    scope: "row"
  }, row.service), /*#__PURE__*/React.createElement("td", null, row.users.toLocaleString()), /*#__PURE__*/React.createElement("td", null, row.active.toLocaleString()), /*#__PURE__*/React.createElement("td", null, row.users ? Math.round(row.active / row.users * 100) + '%' : /*#__PURE__*/React.createElement("span", {
    className: "muted"
  }, "—"))))))))));
}

// Pick the roomiest header layout that fits. A window width alone cannot tell: the company
// name, logo, number of pages and text size all change what the row needs.
function fitHeader(row) {
  const name = row.querySelector('.company-name');
  const fits = () => {
    if (row.scrollWidth > row.clientWidth + 1) return false;
    // Two lines are fine. Cutting the name short is not, unless it is already at full width.
    return !name || name.scrollHeight <= name.clientHeight + 1 || name.offsetWidth >= parseFloat(getComputedStyle(name).maxWidth) - 1;
  };
  delete row.dataset.fit;
  for (const step of ['tight', 'compact', 'stacked']) {
    if (fits()) return;
    row.dataset.fit = step;
  }
}

// A list of links behind a button. It closes on a choice, on Escape and when focus or a click leaves it.
function NavMenu({
  label,
  items,
  current,
  link
}) {
  const [open, setOpen] = useState(false);
  const menu = useRef(null);
  useEffect(() => {
    if (!open) return;
    const outside = e => {
      if (!menu.current.contains(e.target)) setOpen(false);
    };
    document.addEventListener('pointerdown', outside);
    return () => document.removeEventListener('pointerdown', outside);
  }, [open]);
  return /*#__PURE__*/React.createElement("div", {
    className: "nav-menu",
    ref: menu,
    onKeyDown: e => {
      if (e.key !== 'Escape' || !open) return;
      e.preventDefault();
      setOpen(false);
      menu.current.querySelector('button').focus();
    },
    onBlur: e => {
      if (e.relatedTarget && !menu.current.contains(e.relatedTarget)) setOpen(false);
    }
  }, /*#__PURE__*/React.createElement("button", {
    "aria-expanded": open,
    "aria-controls": "nav-menu-list",
    "aria-current": items.some(current) ? 'true' : undefined,
    onClick: () => setOpen(!open)
  }, label, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "down",
    size: 14
  })), /*#__PURE__*/React.createElement("ul", {
    id: "nav-menu-list",
    hidden: !open
  }, items.map(item => /*#__PURE__*/React.createElement("li", {
    key: item.label
  }, /*#__PURE__*/React.createElement("a", link(item, () => setOpen(false)), /*#__PURE__*/React.createElement("strong", null, item.label), /*#__PURE__*/React.createElement("small", null, item.text))))));
}
function ReportHeader(props) {
  const {
    route,
    navigate,
    showPanel,
    model
  } = props;
  const menu = reportMenu(props.sections);
  const row = useRef(null);
  useLayoutEffect(() => {
    fitHeader(row.current);
    if (!window.ResizeObserver) return;
    // The tools change size with the text setting even when the window does not.
    const observer = new ResizeObserver(() => fitHeader(row.current));
    for (const node of [row.current, ...row.current.querySelectorAll('.brand img, .shell-tools > :last-child')]) observer.observe(node);
    return () => observer.disconnect();
  }, []);
  const logo = !model.data.whiteLabel && document.querySelector('link[data-brand]');
  // A white label report carries the assessed company's identity instead of ours.
  const company = model.data.whiteLabel && model.data.tenant?.[0]?.OrgDisplayName;
  const companyLogo = model.data.whiteLabel && model.data.tenantLogo;
  // A logo given with -LogoPath usually spells the name out, so it stands on its own.
  const reportLogo = model.data.whiteLabel && model.data.reportLogo;
  const isCurrent = ({
    view,
    tab
  }) => route.view === view && (tab ? route.tab === tab : !tenantPages.some(item => item.view === view && item.tab && item.tab === route.tab));
  const pageLink = (item, done) => ({
    href: '#' + (item.tab || item.view),
    'aria-current': isCurrent(item) ? 'page' : item.also === route.view ? 'true' : undefined,
    onClick: e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      done?.();
      navigate(item.view, item.tab && {
        tab: item.tab
      });
    }
  });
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
    className: "shell-wrap nav-layout",
    ref: row
  }, /*#__PURE__*/React.createElement("div", {
    className: "brand"
  }, reportLogo ? /*#__PURE__*/React.createElement("img", {
    className: "company-logo report-logo",
    src: reportLogo,
    alt: company || 'Company logo',
    title: company || undefined
  }) : /*#__PURE__*/React.createElement(React.Fragment, null, logo && /*#__PURE__*/React.createElement("img", {
    width: "28",
    height: "28",
    src: logo.href,
    alt: ""
  }), companyLogo && /*#__PURE__*/React.createElement("img", {
    className: "company-logo",
    src: companyLogo,
    alt: ""
  }), /*#__PURE__*/React.createElement("strong", {
    className: company ? 'company-name' : undefined,
    title: company || undefined
  }, logo ? logo.dataset.brand : company || 'Assessment'))), /*#__PURE__*/React.createElement("nav", {
    "aria-label": "Report navigation"
  }, menu.map(item => item.items ? /*#__PURE__*/React.createElement(NavMenu, {
    key: item.label,
    ...item,
    current: isCurrent,
    link: pageLink
  }) : /*#__PURE__*/React.createElement("a", {
    key: item.view,
    ...pageLink(item)
  }, item.label))), /*#__PURE__*/React.createElement("div", {
    className: "shell-tools"
  }, /*#__PURE__*/React.createElement("a", {
    className: "icon-button guide-link",
    title: pageLabels.guide,
    ...pageLink({
      view: 'guide'
    })
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "verify"
  }), /*#__PURE__*/React.createElement("span", null, "How to use")), /*#__PURE__*/React.createElement("button", {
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
  })), /*#__PURE__*/React.createElement("a", {
    className: "icon-button",
    "aria-label": pageLabels.assessment,
    title: "Details: what was collected, permissions and source tables",
    ...pageLink({
      view: 'assessment'
    })
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "records"
  })), /*#__PURE__*/React.createElement("button", {
    className: "btn primary",
    onClick: () => showPanel('export')
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "download",
    size: 16
  }), " ", /*#__PURE__*/React.createElement("span", null, "Export")))));
}

// Written by Export-M365RedactedReport. Counts here can differ from the original report,
// so the reason stands on every page and on paper.
function RedactionNotice({
  names,
  decisions
}) {
  return /*#__PURE__*/React.createElement("p", {
    className: "copy-label",
    role: "note"
  }, "Names of the organization, accounts, groups, apps and domains are left out of this copy, as are source records, notes and history. Values that could name one show as Withheld.", names > 0 && ' ' + names + (names === 1 ? ' check shows' : ' checks show') + ' a general name for the same reason.', decisions > 0 && ' ' + decisions + (decisions === 1 ? ' check had an accepted risk or attestation and counts' : ' checks had an accepted risk or attestation and count') + ' as open here.');
}
function ReportApp() {
  const work = useReportWork();
  const {
    model
  } = work;
  const tenant = model.data.tenant?.[0] || {};
  const prefs = usePreferences(tenant.TenantId || model.data.assessmentDecisions?.tenantId);
  const nav = useReportNavigation(model);
  usePrintLayout(model);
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
    sections: reportSections(model),
    copyText,
    notify
  };
  const boundary = ReportDelivery.boundary(model);
  // "Full" is the default -ReportMode, not the assessment's scope. Beside the title it
  // reads as "everything was assessed", so say what the file holds instead.
  const contents = boundary.privateRun ? 'Source records embedded' : boundary.lightweight ? 'Lightweight report' : '';
  const partial = model.collection.sections.label;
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
  }), "Back"), !model.data.whiteLabel && /*#__PURE__*/React.createElement(React.Fragment, null, tenant.OrgDisplayName && /*#__PURE__*/React.createElement("strong", null, tenant.OrgDisplayName), /*#__PURE__*/React.createElement("span", {
    className: "report-title"
  }, "Microsoft 365 security assessment", boundary.lightweight && ' · Lightweight')), partial && /*#__PURE__*/React.createElement("button", {
    className: "shell-link run-scope",
    "data-print": "",
    onClick: () => navigate('assessment', {
      tab: 'collection'
    })
  }, partial, /*#__PURE__*/React.createElement("span", {
    className: "sr"
  }, " · Review sections")), !boundary.blocked && /*#__PURE__*/React.createElement("span", {
    className: "report-sensitivity"
  }, /*#__PURE__*/React.createElement(ShellIcon, {
    name: "lock",
    size: 14
  }), model.data.redacted ? 'Redacted copy' : 'Contains sensitive assessment data'), scope?.quickScan && /*#__PURE__*/React.createElement("strong", {
    className: "quick-scan"
  }, "Quick Scan · Critical and high severity only")), /*#__PURE__*/React.createElement("div", {
    className: "flex report-meta"
  }, !isNaN(timestamp.valueOf()) && /*#__PURE__*/React.createElement("time", {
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
  }, "Unverified private content detected. Do not distribute this report. Embedded sources and file copies are disabled."), model.data.redacted && /*#__PURE__*/React.createElement(RedactionNotice, model.data.redacted), window.REPORT_OVERRIDES?.copyKind && /*#__PURE__*/React.createElement("div", {
    className: "copy-label"
  }, window.REPORT_OVERRIDES.copyKind === 'working' ? 'Working copy' : 'Shared copy', " · Hashes refer to the original assessment."), work.warning && /*#__PURE__*/React.createElement("p", {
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
  }), " Private · Offline", contents && ' · ' + contents), /*#__PURE__*/React.createElement("button", {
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
      copy: 'Copy manually',
      export: 'Export report'
    }[panel.kind],
    close: dismiss,
    wide: panel.kind === 'export'
  }, panel.kind === 'search' && /*#__PURE__*/React.createElement(ReportSearch, {
    ...props,
    dismiss: dismiss
  }), panel.kind === 'export' && /*#__PURE__*/React.createElement(ExportPanel, props), panel.kind === 'preferences' && /*#__PURE__*/React.createElement(AppearancePanel, prefs), panel.kind === 'copy' && /*#__PURE__*/React.createElement(React.Fragment, null, /*#__PURE__*/React.createElement("h2", null, "Copy manually"), /*#__PURE__*/React.createElement("p", null, "Your browser blocked clipboard access. Select this text and copy it."), /*#__PURE__*/React.createElement("textarea", {
    "data-initial-focus": true,
    readOnly: true,
    rows: "6",
    "aria-label": "Text to copy",
    value: panel.value,
    onFocus: e => e.target.select()
  }))), !row && toast);
}
ReactDOM.createRoot(document.getElementById('root')).render(/*#__PURE__*/React.createElement(ReportApp, null));
