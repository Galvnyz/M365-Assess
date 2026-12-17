function PlanGroup({group, rows, plan, copyText, navigate, selected, select, move, openFinding, drag}) {
  const [expanded, setExpanded] = useState(false);
  const labels = [...new Set(rows.map(row => plan[row.instanceId]?.owner || 'Suggested · ' + ReportPlan.team(row)))];
  const fullySelected = group.ids.every(id => selected.has(id));
  return <article className="plan-group">
    <div className="plan-group-head">
      <input type="checkbox" checked={fullySelected} aria-label={'Select ' + group.label}
        onChange={() => select(group.ids,!fullySelected)}/>
      <button aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
        <span><strong>{group.label}</strong><small>{labels.join(', ')}</small></span>
        <span>{briefCheckCount(rows.length)}</span>
        <ShellIcon name={expanded ? 'back' : 'forward'} size={15}/>
      </button>
    </div>
    {expanded && <div className="plan-tasks">
      <button className="shell-link" onClick={() => copyText(ReportPlan.ticket(rows,plan))}>Copy group</button>
      {rows.map(row => {
        const id = row.instanceId;
        return <div key={id} className="plan-task" draggable={row.actionable}
          onDragStart={e => {drag.current = id; e.dataTransfer.setData('text/plain',id);}}
          onDragEnd={() => {drag.current = null;}}>
          <div className="flex">
            <input type="checkbox" checked={selected.has(id)} aria-label={'Select instance ' + id} onChange={e => select([id],e.target.checked)}/>
            <strong>{ReportPlan.action(row)} · {row.checkId}</strong>
            <span>{row.status} · {row.severity} · {row.effort} effort</span>
          </div>
          <p>{row.setting}</p>
          <p>{row.remediation || 'Review this check against the recommended configuration.'}</p>
          <p>Verify · {row.recommended || 'Reassess and attach new evidence.'}</p>
          {plan[id]?.ticket && <p>Ticket · {plan[id].ticket}</p>}
          <div className="flex">
            {row.actionable && <select aria-label={'Move ' + row.checkId} value={row.effectiveLane}
              onChange={e => move([id], {lane:e.target.value})}>
              {Object.entries(ReportPlan.sequence).map(([key,label]) => <option value={key} key={key}>{label}</option>)}
              <option value="reset">Reset timing</option>
            </select>}
            <button className="shell-link" onClick={() => navigate('actions',{edit:id})}>Edit plan or decision</button>
            <button className="shell-link" onClick={() => openFinding(id,'finding',group.ids)}>View finding</button>
            <button className="shell-link" onClick={() => move([id],{hidden:!row.hidden})}>{row.hidden ? 'Restore' : 'Hide'}</button>
          </div>
        </div>;
      })}
    </div>}
  </article>;
}

// Keep the legacy hideKey names in saved copies. Only display settings are
// migrated here. Coverage and investigation warnings are always shown.
const planDisplayGroups = {
  'Briefing': {
    'briefing-indicators':'Compromise check summary',
    'briefing-verdict':'Opening priority',
    'briefing-actions':'First priorities',
    'briefing-stats':'Results summary',
    'posture-score-card':'Microsoft Secure Score',
    'posture-tiles':'Security areas',
  },
  'Scope and scores': {
    'kpi-critical':'Open critical findings',
    'kpi-fails':'Failed checks',
    'kpi-warnings':'Warnings',
    'kpi-passing':'Passing checks',
    'kpi-notassessed':'Not assessed',
  },
  'Roadmap': {
    'roadmap-lane-now':'Now lane',
    'roadmap-lane-next':'Next lane',
    'roadmap-lane-later':'Later lane',
  },
  'Tenant overview': {
    'appendix-tenant':'Directory',
    'appendix-licenses':'Licenses',
    'appendix-mfa-coverage':'MFA and registration',
    'appendix-ca-policies':'Conditional Access policies',
    'appendix-privileged-roles':'Privileged role assignments',
    'appendix-email-auth':'Email authentication',
    'appendix-hybrid-sync':'Hybrid sync',
  },
};
function PlanVisibility({overrides, updateWork}) {
  const hidden = overrides.hiddenElements;
  const unknown = hidden.filter(key => !Object.values(planDisplayGroups).some(group => Object.hasOwn(group,key)));
  const count = (n, label) => n + ' ' + label + (n === 1 ? '' : 's');
  const setHidden = hiddenElements => updateWork({overrides:{...overrides,hiddenElements}});
  return <details className="card">
    <summary>Display edits · {count(hidden.length - unknown.length,'element')} and {count(overrides.hiddenFindings.length,'finding')} hidden</summary>
    <p>Checked items are visible. Collection and investigation warnings stay visible. Hidden content stays in the file and in the assessment scores. Never use hiding for redaction.</p>
    {unknown.length > 0 && <p role="status">{count(unknown.length,'unrecognized display setting')} retained without changing this report. Restore all clears these settings.</p>}
    <div className="plan-display">
      {Object.entries(planDisplayGroups).map(([group,cards]) => <fieldset key={group}>
        <legend>{group}</legend>
        {Object.entries(cards).map(([key,label]) =>
          <label key={key}><input type="checkbox" value={key} checked={!hidden.includes(key)}
            onChange={e => setHidden(e.target.checked ? hidden.filter(k => k !== key) : [...hidden,key])}/>
            {label}</label>)}
      </fieldset>)}
    </div>
    <div className="flex">
      <button className="btn" onClick={() => updateWork({overrides:{...overrides,hiddenElements:[],hiddenFindings:[]}})}>Restore all</button>
      <button className="shell-link" onClick={() => {
        if (window.confirm('Clear assignments, notes, lane and visibility edits? Assessor decisions will be kept.'))
          updateWork({overrides:ReportPlan.normalize({},model)});
      }}>Reset plan</button>
    </div>
  </details>;
}

function ActionsPage(props) {
  const {model,plan,route,navigate,overrides,updateWork,notify,copyText} = props;
  const {query = '', lane = 'all', team = '', mode = 'open', layout = 'list', page = 0} = route;
  const [selected, setSelected] = useState(new Set());
  const drag = useRef(null);
  const resultLink = useRef(null);
  const moveOrigin = useRef(null);
  // A bulk edit or filtered move can remove the triggering control. Keep
  // keyboard users near the results, including when the last row disappears.
  useLayoutEffect(() => {
    if (moveOrigin.current && !moveOrigin.current.isConnected) resultLink.current?.focus();
    moveOrigin.current = null;
  });
  const editor = model.get(route.edit);
  if (editor && !editor.isIndicator) return <PlanEditor key={editor.instanceId} {...props} row={editor}/>;
  const filter = patch => { setSelected(new Set()); navigate('actions',{...route,page:0,...patch},true); };
  const select = (ids, checked) => {
    const next = new Set(selected);
    for (const id of ids) checked ? next.add(id) : next.delete(id);
    setSelected(next);
  };
  const scoped = route.ids && new Set(route.ids);
  const pool = mode === 'open' ? model.open : model.findings;
  const available = pool.filter(row => (mode === 'hidden' ? row.hidden : !row.hidden) &&
    (!scoped || scoped.has(row.instanceId)) && (!team || ReportPlan.team(row) === team) &&
    [row.checkId, row.setting, row.domain, plan[row.instanceId]?.owner, plan[row.instanceId]?.ticket].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
  const board = layout === 'board' && mode === 'open';
  const lanes = Object.entries(ReportPlan.sequence).filter(([id]) => !board || ReportBriefing.laneVisible(overrides,id));
  // Bulk edits and scoped exports can only target rows in displayed columns.
  const rows = available.filter(row => board ? lanes.some(([id]) => id === row.effectiveLane)
    : lane === 'all' || row.effectiveLane === lane);
  const chosen = rows.filter(row => selected.has(row.instanceId));
  function move(ids, patch) {
    const requested = new Set(ids);
    const current = rows.filter(row => requested.has(row.instanceId) && (!patch.lane || row.actionable));
    if (!current.length) return;
    moveOrigin.current = document.activeElement;
    updateWork({overrides:ReportPlan.change(overrides,current.map(r => r.instanceId),patch)});
    setSelected(new Set());
    notify('Updated ' + briefCheckCount(current.length));
  }
  function groups(list) {
    const all = ReportBriefing.groups(list);
    const last = Math.max(0,Math.ceil(all.length/30)-1);
    const start = Math.min(last,page) * 30;
    return <>
      <div className="plan-groups">
        {all.slice(start,start+30).map(group => <PlanGroup key={group.ids[0]} {...props} group={group}
          rows={group.ids.map(model.get)} {...{selected, select, move, drag}}/>)}
        {!list.length && <p>No matching checks.</p>}
      </div>
      {last > 0 && <div className="flex">
        <button className="btn" disabled={!start} onClick={() => filter({page:start/30-1})}>Previous groups</button>
        <button className="btn" disabled={page>=last} onClick={() => filter({page:page+1})}>Next groups</button>
      </div>}
    </>;
  }
  const selectedIds = chosen.map(row => row.instanceId);
  return <section className="work-plan">
    <div>
      <h1>Remediation plan</h1>
      <p>Group related checks, assign owners and record decisions. Changes stay in this report until you export them.</p>
    </div>
    <div className="tabs">
      <button aria-pressed={!board && mode !== 'decisions'} onClick={() => filter({layout:'list',mode:'open'})}>List</button>
      <button aria-pressed={board} onClick={() => filter({layout:'board',mode:'open',lane:'all'})}>Roadmap</button>
      <button aria-pressed={mode === 'decisions'} onClick={() => filter({mode:'decisions'})}>Decisions ({model.decisions.length})</button>
    </div>
    {mode === 'decisions' ? <PlanDecisions {...props}/> : <>
      <div className="flex">
        <button className="btn" disabled={!rows.length} onClick={() => ReportDelivery.save('Assessment-Plan.csv',
          ReportDelivery.actionCsv(rows,plan),'text/csv;charset=utf-8')}>Export plan CSV ({rows.length})</button>
        <input type="search" aria-label="Find task, owner or check" placeholder="Find task, owner or check"
          value={query} onChange={e => filter({query:e.target.value})}/>
        <select aria-label="Plan scope" value={mode} onChange={e => filter({mode:e.target.value,layout:'list',lane:'all'})}>
          <option value="open">Open work</option><option value="all">All findings</option><option value="hidden">Hidden findings</option>
        </select>
        <select aria-label="Suggested team" value={team} onChange={e => filter({team:e.target.value})}>
          <option value="">All teams</option>
          {[...new Set(model.findings.map(ReportPlan.team))].sort().map(name => <option key={name}>{name}</option>)}
        </select>
        <button className="shell-link" onClick={() => {setSelected(new Set());navigate('actions',{},true);}}>Reset filters</button>
      </div>
      {!board && mode === 'open' && <div className="tabs">
        {Object.entries({all:'All',...ReportPlan.sequence}).map(([id,label]) =>
          <button key={id} aria-pressed={lane === id} onClick={() => filter({lane:id})}>{label} ({available.filter(row => id === 'all' || row.effectiveLane === id).length})</button>)}
      </div>}
      <div className="flex">
        <span role="status" id="plan-result-count">
          {briefCheckCount(rows.length)} · {ReportBriefing.groups(rows).length} work groups
          {chosen.length > 0 && <strong> · {chosen.length} selected</strong>}
        </span>
        <button className="shell-link" disabled={!rows.length} onClick={() => select(rows.map(r => r.instanceId),chosen.length !== rows.length)}>
          {rows.length && rows.length === chosen.length ? 'Clear selection' : 'Select all matching'}
        </button>
        <button ref={resultLink} aria-describedby="plan-result-count" className="shell-link" onClick={() => navigate('explore',{ids:rows.map(r => r.instanceId),title:'Plan results'})}>See matching checks</button>
      </div>
      {chosen.length > 0 && <div className="flex card">
        {chosen.every(row => row.actionable) && Object.entries(ReportPlan.sequence).map(([id,label]) =>
          <button key={id} className="btn" onClick={() => move(selectedIds,{lane:id})}>Move to {label}</button>)}
        <button className="btn" onClick={() => move(selectedIds,{hidden:mode !== 'hidden'})}>{mode === 'hidden' ? 'Restore selected' : 'Hide selected'}</button>
        <button className="btn" onClick={() => copyText(ReportPlan.ticket(chosen,plan))}>Copy selected tasks</button>
      </div>}
      {board && lanes.length < Object.keys(ReportPlan.sequence).length && <p role="status">
        {briefCheckCount(available.length - rows.length)} in hidden lanes. Use Display edits to restore lanes or open List to review all tasks.
      </p>}
      {board ? <div className="plan-board">{lanes.map(([id,label]) => {
        const list = rows.filter(row => row.effectiveLane === id);
        return <section key={id} onDragOver={e => {if (drag.current) e.preventDefault();}}
          onDrop={e => {e.preventDefault(); if (drag.current) move([drag.current],{lane:id}); drag.current=null;}}>
          <h2>{label} ({list.length})</h2>{groups(list)}
        </section>;
      })}</div> : groups(rows)}
      <details><summary>How prioritization works</summary>
        <p>Original timing comes from the assessment’s severity and effort rules. Local timing overrides affect only the plan. Active decisions remove matching work from the open queue. Expand a group to move checks with the timing menu or drag an individual task between roadmap columns.</p>
      </details>
    </>}
    <PlanVisibility {...props}/>
  </section>;
}
reportViews.actions = ActionsPage;
