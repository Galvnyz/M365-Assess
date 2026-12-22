// Findings grouped by security area or domain. The verdicts come from the same
// rules as the Briefing (ptDeriveTile), so an area never reads differently here.
const ExploreAreas = (() => {
  const areas = {
    signin:{icon:'key', about:'MFA, risk policies and older sign-in methods'},
    admin:{icon:'shield', about:'Admin MFA, privileged roles and emergency accounts'},
    apps:{icon:'apps', about:'App permissions and who can approve them'},
    email:{icon:'mail', about:'SPF, DKIM, DMARC, forwarding and phishing protection'},
    external:{icon:'globe', about:'Guests, SharePoint sharing and Teams external access'},
    devices:{icon:'devices', about:'Compliance policies, enrollment and device join'},
    audit:{icon:'records', about:'Mailbox and unified audit logging'},
  };
  const domains = {
    'Conditional Access':'choice', 'Enterprise Apps':'apps', 'Entra ID':'person', 'Exchange Online':'mail',
    Intune:'devices', Defender:'shield', 'SharePoint & OneDrive':'folder', Teams:'groups',
    'Purview / Compliance':'records', 'Power BI':'chart', 'Power Platform':'bolt', Forms:'records',
    'Active Directory':'building', Azure:'cloud', 'SOC 2':'checkCircle', 'Value Opportunity':'chart',
  };
  const states = {bad:'warning', warn:'warning', partial:'partial', missing:'ban', na:'minus', good:'checkCircle'};
  const order = Object.keys(states);
  // Information-only results are listed apart from reviews, because nobody has to act on them.
  const results = [['Pass','pass',c => c.Pass], ['Fail','fail',c => c.Fail], ['Warning','warn',c => c.Warning],
    ['Needs review','review',c => c.Review], ['Info','info',c => c.Info],
    ['Not measured','unmeasured',(c,all) => all.unassessed + all.other]];
  const severity = tile => PT_SEV_RANK[tile.top?.severity] ?? 9;

  // A selection opened from another page covers only some checks, so tenant-wide
  // figures and areas without a selected check are left out.
  function project(model, entries, key, scoped) {
    const collected = !!model.data.collection?.collectors?.length;
    const names = [...new Set(entries.flatMap(e => e.values[key]))];
    const defs = key === 'area' ? PT_TILE_DEFS.filter(def => !scoped || names.includes(def.id))
      : names.map(name => ({id:name, label:name, prefixes:['']}));
    const tiles = defs.map(def => {
      const rows = entries.filter(e => e.values[key].includes(def.id)).map(e => e.row);
      const sections = !collected && rows.length ? []
        : def.sections || [...new Set(rows.map(row => row.section).filter(Boolean))];
      const tile = ptDeriveTile({...def, sections, metric:scoped ? null : def.metric}, {...model.data, findings:rows});
      const measured = ReportModel.summarize(rows);
      const {open, observed} = measured;
      return {...tile, open, observed, top:tile.gaps.find(row => row.actionable), ids:rows.map(row => row.instanceId),
        parts:results.map(([label,id,count]) => ({label, id, count:count(measured.counts,measured)})).filter(part => part.count),
        icon:(key === 'area' ? areas[def.id]?.icon : domains[def.id]) || 'folder', about:key === 'area' ? areas[def.id]?.about : null};
    });
    // Nothing to show when no area holds a result.
    return tiles.some(tile => tile.total) ? tiles.sort((a,b) => order.indexOf(a.state) - order.indexOf(b.state) ||
      severity(a) - severity(b) || b.open - a.open || a.label.localeCompare(b.label)) : [];
  }
  function notes(tile) {
    if (!tile.total) return [];
    return [tile.missingSections.length && tile.missingSections.join(' and ') + ' not run',
      tile.incomplete.length && tile.incomplete.length + (tile.incomplete.length === 1 ? ' source' : ' sources') + ' incomplete'].filter(Boolean);
  }
  return {project, notes, states, order};
})();

function ExploreAreaCard({tile, select, openFinding}) {
  const {parts, observed, metric, top} = tile;
  const notes = ExploreAreas.notes(tile);
  return <article className="card area-card" data-state={tile.state}>
    <header>
      <span className="area-icon"><ShellIcon name={tile.icon} size={22}/></span>
      <h2>{tile.total ? <button className="area-open" onClick={select}>{tile.label}</button> : tile.label}</h2>
      <span className="area-state"><ShellIcon name={ExploreAreas.states[tile.state]} size={15}/>{tile.verdict}</span>
    </header>
    {tile.about && <p className="area-about">{tile.about}</p>}
    {tile.reason && <p>{tile.reason}</p>}
    {tile.total > 0 && <>
      <div className="area-score">
        {observed.denominator > 0 && <span><strong>{observed.percent}%</strong> passing</span>}
        <span>{tile.open ? <><b>{tile.open}</b> open of {tile.total}</> : tile.total + (tile.total === 1 ? ' finding' : ' findings') + ', none open'}</span>
      </div>
      <div className="area-bar" aria-hidden="true">{parts.map(({id,count}) => <span key={id} data-part={id} style={{flexGrow:count}}/>)}</div>
      <ul className="area-legend">{parts.map(({label,id,count}) => <li key={id} data-part={id}><b>{count}</b> {label}</li>)}</ul>
    </>}
    {metric && <p className="area-metric"><b data-bad={metric.bad || undefined}>{metric.value}</b> {metric.unit}</p>}
    {top && <button className="area-top" onClick={() => openFinding(top.instanceId,'finding',tile.ids)}>
      <span>Top issue{top.severity && <> · <b data-severity={top.severity}>{top.severity}</b></>}</span>
      <span>{top.setting || top.checkId}</span><ShellIcon name="forward" size={16}/>
    </button>}
    {(tile.total > 0 || notes.length > 0) && <footer>
      <span>{notes.join(' · ')}</span>
      {tile.total > 0 && <span className="area-more" aria-hidden="true">View findings <ShellIcon name="forward" size={15}/></span>}
    </footer>}
  </article>;
}

function ExploreAreaGrid({model, entries, section, scoped, choose, openFinding}) {
  const tiles = useMemo(() => ExploreAreas.project(model,entries,section,scoped),[model,entries,section,scoped]);
  if (!tiles.length) return <p>No {section} groups for the collected checks.</p>;
  const tally = ExploreAreas.order.map(state => tiles.filter(tile => tile.state === state)).filter(list => list.length);
  return <>
    <ul className="area-tally" aria-label={section === 'area' ? 'Security areas by status' : 'Domains by status'}>
      {tally.map(list => <li key={list[0].state} data-state={list[0].state}><span className="area-state">
        <ShellIcon name={ExploreAreas.states[list[0].state]} size={16}/><b>{list.length}</b> {list[0].verdict}</span></li>)}
      <li className="muted">Most urgent first</li>
    </ul>
    <div className="area-grid">{tiles.map(tile => <ExploreAreaCard key={tile.id} tile={tile}
      select={() => choose(tile.id)} openFinding={openFinding}/>)}</div>
  </>;
}
