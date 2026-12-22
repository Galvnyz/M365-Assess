// All plan edits are local overlays keyed by the original observation instance.
// Retain older check-keyed overrides on input, then edit each occurrence separately.
const ReportPlan = (() => {
  const sequence = {now:'Now', soon:'Next', later:'Later'};
  const kinds = {Fail:'Fix', Warning:'Evaluate', Review:'Verify'};
  const key = row => ptBaseId(row.checkId).toUpperCase() + '\n' + row.setting;
  const team = row => row.section || row.domain || 'Unassigned';
  const field = value => typeof value === 'string' ? value : '';
  // Match assessment-decisions.schema.json, including additionalProperties.
  const decisionFields = ['checkId','setting','type','observedValue','approvedBy','evidence','justification','approvedAt','expiresAt','match','observedStatus'];
  const only = (input, fields) => input && typeof input === 'object' && !Array.isArray(input) &&
    Object.keys(input).every(key => fields.includes(key));
  const guid = id => typeof id === 'string' && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(id);
  const action = row => ReportEvidence.caReview(row)?.label || kinds[row.status] || 'Review';
  function normalize(input, model) {
    const keys = id => model.get(id) ? [id] : model.byCheck(id).map(r => r.instanceId);
    const hiddenFindings = new Set();
    const roadmapOverrides = {};
    for (const id of validStrings(input?.hiddenFindings)) for (const ref of keys(id)) hiddenFindings.add(ref);
    for (const [id,lane] of Object.entries(input?.roadmapOverrides || {})) {
      if (Object.hasOwn(sequence,lane)) for (const ref of keys(id)) roadmapOverrides[ref] = lane;
    }
    const items = {};
    if (input?.planning?.schemaVersion === '1.0') {
      for (const [id, entry] of Object.entries(input.planning.items || {})) {
        if (model.get(id)) items[id] = {owner:field(entry?.owner), ticket:field(entry?.ticket), notes:field(entry?.notes)};
      }
    }
    return {...input, hiddenFindings:[...hiddenFindings], hiddenElements:validStrings(input?.hiddenElements),
      roadmapOverrides, planning:{schemaVersion:'1.0',items}};
  }
  function change(overrides, ids, patch) {
    const items = {...overrides.planning.items};
    const moves = {...overrides.roadmapOverrides};
    const hidden = new Set(overrides.hiddenFindings);
    for (const id of ids) {
      if (patch.hidden === true) hidden.add(id);
      if (patch.hidden === false) hidden.delete(id);
      if (patch.lane === 'reset') delete moves[id];
      if (Object.hasOwn(sequence,patch.lane)) moves[id] = patch.lane;
      if (patch.details) {
        if (Object.values(patch.details).some(v => v.trim())) items[id] = {...patch.details};
        else delete items[id];
      }
    }
    return {...overrides, roadmapOverrides:moves, hiddenFindings:[...hidden], planning:{...overrides.planning,items}};
  }
  function documentFor(model) {
    return model.data.assessmentDecisions || {schemaVersion:'1.1', tenantId:model.data.tenant?.[0]?.TenantId || '', decisions:[]};
  }
  function validate(doc, model) {
    const tenant = model.data.tenant?.[0]?.TenantId || model.data.assessmentDecisions?.tenantId;
    if (!guid(tenant) || !guid(doc?.tenantId) || doc.tenantId.toLowerCase() !== tenant.toLowerCase())
      throw new Error('A matching tenant ID is required. Regenerate with the Tenant section.');
    if (!only(doc, ['schemaVersion','tenantId','decisions']) || !ReportModel.decisionVersions.includes(doc.schemaVersion) ||
        !Array.isArray(doc.decisions)) throw new Error('Invalid decision document.');
    const seen = new Set();
    for (const d of doc.decisions) {
      if (!only(d, decisionFields)) throw new Error('Invalid decision fields.');
      if (!/^[A-Z][A-Z0-9-]+$/.test(field(d.checkId)) || !['AcceptedRisk','ManualAttestation'].includes(d.type) ||
          typeof d.observedValue !== 'string' || ![d.setting,d.approvedBy,d.justification,d.evidence].every(v => field(v).trim()))
        throw new Error('Provide the exact scope, observed value, approver, evidence and justification.');
      if (!(ReportModel.decisionTime(d.expiresAt) > ReportModel.decisionTime(d.approvedAt)))
        throw new Error('Provide valid dates. Expiry must follow approval.');
      if (!ReportModel.matchValid(d)) throw new Error('A risk accepted by result must be renewed within 12 months. Choose an earlier expiry.');
      const scope = key(d).toUpperCase();
      if (seen.has(scope)) throw new Error('Duplicate decision scope.');
      seen.add(scope);
    }
    return doc;
  }
  function decide(model, doc, row, form) {
    if (!model.data.tenant?.[0]?.TenantId) throw new Error('Collect the Tenant section before editing decisions.');
    if (row.isIndicator || !Object.hasOwn(kinds,row.status)) throw new Error('This result is ineligible for a decision.');
    const matches = model.findings.filter(r => key(r) === key(row));
    if (matches.length !== 1) throw new Error('Ambiguous scope. More than one observation uses this check and setting.');
    const decision = {
      checkId:ptBaseId(row.checkId).toUpperCase(), setting:row.setting,
      observedValue:String(row.current ?? ''),
      type:row.status === 'Review' ? 'ManualAttestation' : 'AcceptedRisk',
      approvedBy:form.approvedBy.trim(), evidence:form.evidence.trim(), justification:form.justification.trim(),
      approvedAt:form.approvedAt, expiresAt:form.expiresAt,
    };
    if (decision.type === 'AcceptedRisk') {
      decision.match = form.match === 'SameResult' ? 'SameResult' : 'ExactValue';
      if (decision.match === 'SameResult') decision.observedStatus = row.status;
    }
    return validate({...doc, schemaVersion:'1.1', decisions:[...doc.decisions.filter(d => key(d) !== key(row)), decision]}, model);
  }
  function ticket(rows, plan) {
    return rows.map(row => {
      const item = plan[row.instanceId];
      return [
        action(row) + ' · ' + (row.setting || row.checkId),
        [row.checkId, row.instanceId, row.status, row.severity, sequence[row.effectiveLane]].filter(Boolean).join(' · '),
        item?.owner ? 'Owner · ' + item.owner : 'Suggested team · ' + team(row),
        item?.ticket && 'Ticket · ' + item.ticket,
        row.remediation || 'Review the current configuration and recommended value.',
        'Verify · ' + (row.recommended || 'Reassess this check and attach the new evidence.'),
        item?.notes,
      ].filter(Boolean).join('\n');
    }).join('\n\n');
  }
  return {sequence,action,team,normalize,change,documentFor,validate,decide,ticket,key};
})();

function useReportWork() {
  const base = useMemo(() => ReportModel.create(window.REPORT_DATA), []);
  const [work, setWork] = useState(() => {
    const {decisions, ...display} = window.REPORT_OVERRIDES || {};
    const overrides = ReportPlan.normalize(display,base);
    if (!decisions) return {overrides};
    try {
      if (JSON.stringify(decisions) === JSON.stringify(base.data.assessmentDecisions)) return {overrides};
      if (!base.data.tenant?.[0]?.TenantId) throw new Error('No collected tenant ID for a saved decision.');
      return {overrides, decisions:ReportPlan.validate(decisions,base)};
    } catch (err) {
      return {overrides, warning:'Saved decisions could not be applied. ' + err.message};
    }
  });
  const markSaved = useCallback(() => setWork(prev => ({...prev,dirty:false})),[]);
  const unsaved = !!work.dirty;
  useEffect(() => {
    if (!unsaved) return;
    const warn = e => { e.preventDefault(); e.returnValue = ''; };
    window.addEventListener('beforeunload',warn);
    return () => window.removeEventListener('beforeunload',warn);
  },[unsaved]);
  const [asOf, setAsOf] = useState(Date.now);
  const updateWork = useCallback(patch => {
    setWork(prev => ({...prev,...patch,dirty:true}));
    setAsOf(Date.now());
  },[]);
  const decisions = work.decisions || ReportPlan.documentFor(base);
  useEffect(() => {
    // Recheck on the next approval or expiry and when resuming a suspended tab.
    const now = Date.now();
    const times = decisions.decisions.flatMap(d => [Date.parse(d.approvedAt),Date.parse(d.expiresAt)]).filter(t => t > now);
    const refresh = () => setAsOf(Date.now());
    const next = times.reduce((a,b) => Math.min(a,b), Infinity);
    const timer = Number.isFinite(next) ? setTimeout(refresh,Math.min(2147483647,next-now+1)) : null;
    document.addEventListener('visibilitychange',refresh);
    return () => { clearTimeout(timer); document.removeEventListener('visibilitychange',refresh); };
  },[decisions,asOf]);
  const model = useMemo(() => ReportModel.create(base.data, {overrides:work.overrides,decisions:work.decisions,asOf}), [base,work,asOf]);
  return {model, plan:work.overrides.planning.items, overrides:work.overrides, decisions, updateWork, markSaved, dirty:unsaved, warning:work.warning};
}
