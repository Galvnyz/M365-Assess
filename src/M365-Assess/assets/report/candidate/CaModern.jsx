// Resolve each policy against the selected sign-in once, then check its
// assignment once per account, even when it supplies several controls.
const CaModern = (() => {
  const priority = ['covered','unknown','conditional','excluded','optional','report','untargeted','outside','disabled','gap'];
  const labels = {gap:'Not covered',conditional:'Conditional',unknown:'Needs verification',blocked:'Access blocked',covered:'Covered'};
  const causes = {excluded:'Excluded',optional:'Optional grant',report:'Report-only',untargeted:'Not targeted',
    outside:'Outside sign-in scope',disabled:'Policy disabled',gap:'No matching policy'};
  const bucket = result => Object.hasOwn(labels,result) ? result : 'gap';
  function prepare(inventory,filters,preview,cells) {
    const rules = [];
    const blocks = cells.map(c => cells.findIndex(b => b.client === c.client && b.key === 'block'));
    for (const p of inventory.policies) {
      if (!p.appPolicy) continue;
      const slots = cells.filter(c => p.clientList.includes(c.client) && p.offers(c.key));
      if (!slots.length) continue;
      const scope = CaAnalysis.scope(p,{...filters,subject:null,assignment:{status:'In scope'},
        label:inventory.label,describeMismatch:true});
      const restrictions = [...(scope.reasons || [])];
      if (scope.exceptions?.length) restrictions.push('Excludes '+scope.exceptions.map(e => inventory.label(e.id)).join(', '));
      const {unknown} = CaPolicyAudience.grants(p);
      const limits = restrictions.join(', ');
      const state = !p.enabled && !p.preview ? 'disabled' : scope.outside ? 'outside' : scope.out ? 'excluded' :
        p.preview && !preview ? 'report' : '';
      const skip = state === 'disabled' || state === 'outside';
      rules.push({p,slots,state,skip,limits,out:scope.out || scope.outside,unknown});
    }
    function evaluate(person,focus) {
      const results = Array(cells.length).fill('gap');
      const evidence = [];
      for (const {p,slots,state,skip,limits,out,unknown} of rules) {
        const assignment = skip ? null : person.match(p);
        const status = assignment?.status;
        for (const c of slots) {
          const i = c.slot;
          if (focus && i !== focus.slot && i !== blocks[focus.slot]) continue;
          const kind = skip ? state : status === 'Not targeted' ? 'untargeted' : state ||
            (status === 'Excluded' ? 'excluded' :
              status === 'Needs verification' || !p.d.clients.length || (unknown && c.key !== 'session') ? 'unknown' :
              p.optional(c.key) ? 'optional' : limits ? 'conditional' : 'covered');
          if (priority.indexOf(kind) < priority.indexOf(results[i])) results[i] = kind;
          if (!focus || (i !== focus.slot && kind !== 'covered')) continue;
          const why = {
            disabled:'Disabled policies do not enforce controls.',
            outside:out,
            report:'Report-only policies do not enforce controls.',
            excluded:out, optional:'This policy allows another grant instead.',
            conditional:'Limited to these conditions · '+limits,
            unknown:!p.d.clients.length ? 'Client types are missing.' : unknown ? 'Verify the grant operator.' : '',
            covered:c.key === 'block' ? 'This policy blocks access.' : 'Required across the selection.',
          }[kind];
          evidence.push({p,kind:i === focus.slot ? kind : 'blocked',note:[why,assignment?.note].filter(Boolean).join(' ')});
        }
      }
      for (const {slot,key} of cells) {
        if (person.uncertain) results[slot] = 'unknown';
        else if (key !== 'block' && results[blocks[slot]] === 'covered') results[slot] = 'blocked';
        else if (!inventory.complete && results[slot] !== 'covered') results[slot] = 'unknown';
      }
      if (!focus) return results;
      const kind = results[focus.slot];
      evidence.sort((a,b) => priority.indexOf(a.kind)-priority.indexOf(b.kind));
      const first = evidence.find(e => e.kind === kind);
      const reason = person.uncertain ? 'Membership in the selected assignment could not be verified.' :
        first ? first.p.name+' · '+first.note :
        kind === 'unknown' ? 'The policy inventory is incomplete.' :
        'No matching policy for '+CaAnalysis.protections[focus.key]+' on '+CaAnalysis.clients[focus.client]+'.';
      return {kind,title:causes[kind] || labels[kind],reason,evidence};
    }
    return evaluate;
  }
  function counts(rows,cells) {
    const totals = cells.map(() => ({}));
    for (const {modern} of rows) {
      for (let i=0;i<modern.length;i++) {
        const result = modern[i];
        totals[i][result] = (totals[i][result] || 0)+1;
      }
    }
    return totals;
  }
  function summary(c,counts,total,preview) {
    if (!total) return {headline:'No accounts',hint:'Check assignment',tone:'none'};
    const n = counts.covered || 0, block = c.key === 'block';
    const headline = n.toLocaleString()+' of '+total.toLocaleString()+(preview ? ' would be ' : ' ')+(block ? 'blocked' : 'covered');
    const remaining = ['blocked',...priority.slice(1)].filter(k => counts[k]);
    const descriptions = {excluded:'excluded',optional:'optional',unknown:'to verify',conditional:'conditional',
      report:'report-only',untargeted:'not targeted',blocked:'blocked instead',outside:'outside scope'};
    const hint = remaining.slice(0,2).map(k => descriptions[k] ? counts[k].toLocaleString()+' '+descriptions[k] : causes[k])
      .join(' · ')+(remaining.length > 2 ? ' · more' : '');
    const tone = block ? 'neutral' : n === total ? 'full' : counts.unknown || n || counts.excluded ? 'partial' :
      counts.conditional || counts.report || counts.optional ? 'limited' : 'none';
    return {headline,hint,tone};
  }
  return {prepare,counts,summary,labels,bucket};
})();

// The two client panels share the same population, including uncertain
// membership in a selected group/role. Only page-sized details retain evidence.
function useCaCoverageScan({directory,inventory,filters,matches,preview,matrix,accountScope}) {
  const {dir} = directory;
  const hasDirectory = !!dir?.users.length && !matches;
  const cells = useMemo(() => matrix.flat(),[matrix]);
  const legacy = useMemo(() => CaLegacy.prepare(inventory,filters,preview,hasDirectory || !!matches),
    [inventory,filters,preview,hasDirectory,matches]);
  const modern = useMemo(() => hasDirectory && CaModern.prepare(inventory,filters,preview,cells),
    [hasDirectory,inventory,filters,preview,cells]);
  const identify = useMemo(() => {
    const audience = filters.subject ? [{kind:filters.kind,id:filters.subject}] : null;
    return user => {
      const person = CaUsers.identity(user,dir,inventory.label);
      const selection = audience && person.evaluate(audience);
      if (selection && !selection.yes.length && !selection.pending.length) return null;
      const assignments = new Map();
      return {uncertain:!!selection?.pending.length,match(p) {
        if (!assignments.has(p)) assignments.set(p,person.match(p));
        return assignments.get(p);
      }};
    };
  },[filters,dir,inventory]);
  const scan = useCallback(user => {
    const person = identify(user);
    return person ? {results:legacy(person).results,modern:modern(person)} : {outside:true};
  },[identify,legacy,modern]);
  const empty = useMemo(() => ({users:[]}),[]);
  const {rows:all,progress} = useCaDirectoryScan(hasDirectory ? dir : empty,scan);
  // Keep the scan independent of the toggle. Both panels and their drilldowns
  // use the same subset, without re-evaluating policies when it changes.
  const scoped = useMemo(() => all?.filter(r => !r.outside),[all]);
  const {rows,disabled,otherType,otherAdmin,unverified,accountNote} = useCaAccountScope(scoped,accountScope);
  const totals = useMemo(() => hasDirectory && rows && CaModern.counts(rows,cells),[hasDirectory,rows,cells]);
  const record = !hasDirectory && legacy(null,matches,true);
  const explain = user => legacy(identify(user),null,true);
  const describe = (user,cell) => modern(identify(user),cell);
  const scopeKey = [accountScope.type,accountScope.admin,accountScope.includeDisabled].join('-');
  return {hasDirectory,progress,rows,disabled,otherType,otherAdmin,unverified,scopeKey,accountNote,record,explain,describe,totals};
}

function CaModernBreakdown({coverage,cell,preview,...props}) {
  const {rows} = coverage;
  const block = cell.key === 'block';
  const labels = block ? {...CaModern.labels,gap:'No block found',covered:'Blocked'} : CaModern.labels;
  const groups = useMemo(() => {
    const buckets = new Map(Object.keys(CaModern.labels).map(key => [key,[]]));
    for (const row of rows) buckets.get(CaModern.bucket(row.modern[cell.slot])).push(row);
    return buckets;
  },[rows,cell]);
  const initial = [...groups].find(([,items]) => items.length)?.[0] || '';
  function describe({user}) {
    const detail = coverage.describe(user,cell);
    if (detail.kind === 'covered') detail.title = preview ? (block ? 'Would be blocked' : 'Would be covered') : labels.covered;
    return detail;
  }
  return <CaCoverageRoster {...{...props,rows,groups,labels,initial,describe}} filterLabel="Filter modern coverage"/>;
}
