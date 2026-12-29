// The candidate reads a snapshot. Collected values, current decisions and local
// visibility/lane choices are distinct, even when a working copy is reopened.
const ReportModel = (() => {
  const statuses = ['Pass', 'Fail', 'Warning', 'Review', 'Info', 'Skipped', 'Unknown', 'NotApplicable', 'NotLicensed'];
  const statusLabels = {NotApplicable:'Not applicable', NotLicensed:'Not licensed', NotCollected:'Not collected'};
  const statusLabel = status => Object.hasOwn(statusLabels, status) ? statusLabels[status] : status;
  // An Unknown check is one whose data could not be read, unless the collector
  // recorded how it obtained the data and still could not settle the answer.
  // Recorded statuses stay as they are: baselines, decisions and JSON use them.
  // Keep in step with Get-ResultStatusLabel in AssessmentDecisions.ps1.
  const outcome = row => row.status === 'Unknown' &&
    !['Direct','Derived','Inferred'].includes(row.evidence?.collectionMethod) ? 'NotCollected' : row.status;
  const resultLabel = row => statusLabel(outcome(row));
  // Plain names for an assessor decision. A state other than Active explains why
  // the finding is back in the open queue, so it always travels with the type.
  const decisionTypes = {AcceptedRisk:'Accepted risk', ManualAttestation:'Attested'};
  const decisionStates = {Active:'Active', Expired:'Expired', EvidenceChanged:'Evidence changed', Ambiguous:'Matches several checks',
    Future:'Not in effect yet', Ineligible:'Does not apply', Unmatched:'No matching check'};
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
  const matchValid = d => d.match === undefined || d.match === null || d.match === 'ExactValue' ||
    (byResult(d) && ['Fail', 'Warning'].includes(d.observedStatus) && decisionTime(d.expiresAt) - decisionTime(d.approvedAt) <= renewalLimit);
  const riskHolds = (d, row) => byResult(d) ? row.status === 'Warning' || row.status === d.observedStatus
    : String(row.current ?? '') === d.observedValue;
  const unassessedOutcomes = ['NotCollected', 'Unknown', 'Skipped', 'NotLicensed', 'NotApplicable'];
  const lanes = ['now', 'soon', 'later'];
  // The sections a default run covers, in Invoke-M365Assessment's -Section order.
  const standardSections = {Tenant:'Tenant', Identity:'Identity', Licensing:'Licensing', Email:'Email', Intune:'Intune',
    Security:'Security', Collaboration:'Collaboration (SharePoint, Teams, Forms)', PowerBI:'Power BI',
    PowerPlatform:'Power Platform', Hybrid:'Hybrid'};
  const optInSections = {Inventory:'Inventory', ActiveDirectory:'Active Directory', SOC2:'SOC 2',
    ValueOpportunity:'Value Opportunity', Compromise:'Compromise Indicators'};
  const empty = Object.freeze([]);
  const list = value => Array.isArray(value) ? value : empty;
  const snapshots = new WeakSet();
  const eligible = status => ['Fail', 'Warning', 'Review'].includes(status);
  const hunt = row => row.isIndicator === true || /^IOC-/i.test(row.checkId);
  const nonblank = s => typeof s === 'string' && !!s.trim();
  // Date.parse alone rolls e.g. February 30 into March, extending a decision
  // PowerShell would reject. Require the wire format and a real calendar date.
  function decisionTime(value) {
    if (typeof value !== 'string' ||
        !/^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/i.test(value)) return NaN;
    const day = value.slice(0,10);
    const time = Date.parse(value);
    return Number.isFinite(time) && new Date(day).toISOString().slice(0,10) === day ? time : NaN;
  }

  // Preserve unknown JSON, including false, zero, null and empty collections.
  // Never freeze window.REPORT_DATA itself. Reuse the snapshot on subsequent edits.
  function snapshot(input) {
    if (!input || typeof input !== 'object' || snapshots.has(input)) return input;
    const copy = Array.isArray(input)
      ? input.map(snapshot)
      : Object.fromEntries(Object.entries(input).map(([key, value]) => [key, snapshot(value)]));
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
    return Object.freeze({ numerator, denominator, percent: denominator ? Math.round(100 * numerator / denominator) : null });
  }

  function summarize(rows) {
    const counts = Object.fromEntries(statuses.map(s => [s, 0]));
    const outcomes = Object.fromEntries([...statuses, 'NotCollected'].map(s => [s, 0]));
    const laneCounts = { now: 0, soon: 0, later: 0 };
    let total = 0, other = 0, open = 0;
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
      total, other, scored, counts: Object.freeze(counts), outcomes: Object.freeze(outcomes), unavailable,
      unassessed: unavailable + counts.NotApplicable,
      observed: ratio(counts.Pass, scored),
      readiness: ratio(counts.Pass, scored + counts.Review),
      // A check the tenant has no license for is an unprotected area, so it lowers this
      // rate only. The observed rate is already adjusted to the licenses in place.
      withUnlicensed: ratio(counts.Pass, scored + counts.NotLicensed),
      open, lanes: Object.freeze(laneCounts),
    });
  }

  // "12 not collected", "3 skipped": why checks have no result, largest gap in evidence first.
  const unassessedReasons = (totals, keys = unassessedOutcomes) => keys.filter(key => totals.outcomes[key])
    .map(key => totals.outcomes[key] + ' ' + statusLabel(key).toLowerCase());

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
    const validTenant = /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(document?.tenantId) &&
      (tenant ? String(tenant).toLowerCase() === document.tenantId.toLowerCase() : document === data.assessmentDecisions);
    const now = asOf instanceof Date ? asOf.getTime() : typeof asOf === 'number' ? asOf : Date.parse(asOf);

    function state(d) {
      const found = matches(scope(d));
      if (!found.length) return 'Unmatched';
      if (found.length !== 1 || byScope(scope(d).toUpperCase()).length !== 1) return 'Ambiguous';
      const row = found[0];
      const from = decisionTime(d.approvedAt), until = decisionTime(d.expiresAt);
      if (!validTenant || !decisionVersions.includes(document.schemaVersion) || !matchValid(d) || !Number.isFinite(now) || !(until > from) ||
          !/^[A-Z][A-Z0-9-]+$/.test(d.checkId) || typeof d.observedValue !== 'string' ||
          ![d.setting, d.approvedBy, d.justification, d.evidence].every(nonblank)) return 'Ineligible';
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
      const result = { ...d, state: state(d) };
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
      if (!row || !source || sourcesForId.length !== 1 || source.availability !== 'Available' ||
          typeof ref.sourceId !== 'string' || !/^s[1-9]\d*$/.test(ref.sourceId) ||
          typeof source.fileName !== 'string' || !/^[^\\/:*?"<>|\x00-\x1f]+\.csv$/i.test(source.fileName) ||
          fileGroup(source.fileName.toLowerCase()).length !== 1 || reportGroup(destination).length !== 1 ||
          recordGroup(ref.sourceId + ':' + ref.ordinal).length !== 1 ||
          !Number.isSafeInteger(source.rowCount) || !Number.isSafeInteger(ref.ordinal) ||
          ref.ordinal < 1 || ref.ordinal > source.rowCount ||
          !nonblank(row.checkId) || ref.checkId !== row.checkId || ref.setting !== row.setting) continue;
      links.set(destination, Object.freeze({
        sourceId: ref.sourceId, fileName: source.fileName, ordinal: ref.ordinal,
      }));
    }
    if (links.size !== refs.length) warnings.push('Some record links are ambiguous or stale. Check the original sources.');
    return { sources, links };
  }

  // Which sections ran, from the collectors recorded for the run. Separate from
  // completeness: a one-section run can collect everything it was asked for.
  function sectionScope(collectors) {
    const ran = new Set(collectors.map(c => c?.Section));
    const names = (labels, wanted) => Object.keys(labels).filter(id => ran.has(id) === wanted).map(id => labels[id]);
    const standard = names(standardSections, true), missing = names(standardSections, false);
    const assessed = [...standard, ...names(optInSections, true)];
    const total = standard.length + missing.length;
    const optional = names(optInSections, false);
    const label = !assessed.length || !missing.length ? ''
      : 'Partial assessment · ' + (assessed.length <= 3 ? assessed.join(', ') + ' only'
        : standard.length + ' of ' + total + ' standard sections');
    return Object.freeze({ assessed, missing, optional, label, names: { ...standardSections, ...optInSections } });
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
    if (collection?.state === 'Incomplete' || incompleteCollectors || missing ||
        totals.other || notCollected) state = 'Incomplete';
    return Object.freeze({ ...collection, collectors, sections: sectionScope(collectors), state, incompleteCollectors, unavailableFindings: totals.unavailable });
  }

  function create(input, { overrides = {}, decisions, asOf = Date.now() } = {}) {
    const data = snapshot(input ?? {});
    const warnings = [];
    const { sources, links } = catalog(data, warnings);
    const document = decisions === undefined ? data.assessmentDecisions : snapshot(decisions);
    const observations = [...list(data.findings), ...list(data.indicators)].filter(Boolean);
    const reviewed = assess(data, observations, document, asOf);
    const byScope = group(reviewed, scope);
    const hidden = new Set(list(overrides?.hiddenFindings));
    const moves = overrides?.roadmapOverrides || {};
    const byId = new Map(), frameworks = new Map();
    const findings = [], indicators = [];
    const instance = (kind, index) => {
      const ref = links.get(kind + ':' + index);
      return ref ? ref.sourceId + '-r' + ref.ordinal : 'g' + kind[0] + '-' + (index + 1);
    };
    const laneOf = (raw, id) => {
      const moved = Object.hasOwn(moves, id) ? moves[id] : moves[raw.checkId];
      return lanes.includes(moved) ? {lane: moved, moved} : {lane: lanes.includes(raw.lane) ? raw.lane : 'later'};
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
          ...raw, raw, outcome: outcome(raw), instanceId, isIndicator, sourceRef, actionable, decision, effectiveLane,
          hidden: hidden.has(instanceId) || hidden.has(raw.checkId),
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
      data, totals, sources, collection, decisions: reviewed, warnings: Object.freeze(warnings),
      findings: Object.freeze(findings), indicators: Object.freeze(indicators),
      open: Object.freeze(findings.filter(row => row.actionable && !row.otherFrameworksOnly)),
      // Open checks that map only to frameworks the assessor did not choose (#1468).
      // They leave the Briefing and the plan, never the pass rates or the findings list.
      elsewhere: Object.freeze(findings.filter(row => row.actionable && row.otherFrameworksOnly)),
      applicable: Object.freeze(list(data.applicableFrameworks).map(id =>
        list(data.frameworks).find(def => def?.id === id)?.full || id)),
      get: id => byId.get(id),
      byRecord: (sourceId, ordinal) => byId.get(sourceId + '-r' + ordinal),
      byCheck: group(byId.values(), row => row.checkId),
      byFramework: id => frameworks.get(id) || empty,
      byDomain: group(findings, row => row.domain),
      byStatus: group(findings, row => row.status),
    });
  }

  return Object.freeze({ create, summarize, decisionTime, decisionNames, decisionLabel, dayCount, decisionVersions, byResult, decisionRule, matchValid, statusLabel, resultLabel, unassessedOutcomes, unassessedReasons });
})();
