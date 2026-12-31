function PlanGroup({group, rows, plan, copyText, navigate, selected, select, move, openFinding, drag, board}) {
  const [expanded, setExpanded] = useState(false);
  const printing = usePrinting();
  const single = rows.length === 1 ? rows[0] : null;
  const labels = [...new Set(rows.map(row => plan[row.instanceId]?.owner
    ? 'Owner · ' + plan[row.instanceId].owner : 'Suggested · ' + ReportPlan.team(row)))];
  const timing = [...new Set(rows.filter(r => r.actionable).map(r => ReportPlan.sequence[r.effectiveLane]))];
  const fullySelected = group.ids.every(id => selected.has(id));
  const partial = !fullySelected && group.ids.some(id => selected.has(id));
  const dragTask = row => row?.actionable && board ? {
    draggable:true,
    onDragStart(e) { drag.current = row.instanceId; e.dataTransfer.setData('text/plain',row.instanceId); },
    onDragEnd() { drag.current = null; },
  } : {};
  const edit = id => navigate('actions',{edit:id});
  return <article className="plan-group" data-selected={fullySelected} {...dragTask(single)}>
    <div className="plan-group-head">
      <button id={'plan-group-' + group.ids[0]} aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
        <span className="plan-meta">
          {!board && timing.length > 0 && <b>{timing.join(' / ')}</b>}
          {single ? <>
            <span>{single.actionable ? ReportPlan.action(single) : ReportModel.resultLabel(single)}</span>
            <b data-severity={single.severity}>{single.severity || 'Unrated'} severity</b>
            {single.effort && <span>{single.effort} effort</span>}
          </> : <b>{briefCheckCount(rows.length)}</b>}
        </span>
        <strong>{group.label}</strong><ShellIcon name="down" size={16}/>
      </button>
      <input type="checkbox" checked={fullySelected} aria-label={'Select ' + group.label} title="Select for bulk actions"
        ref={el => { if (el) el.indeterminate = partial; }}
        onChange={() => select(group.ids,!fullySelected)}/>
    </div>
    <div className="plan-owner">
      <span><ShellIcon name="person" size={15}/>{labels.join(', ')}</span>
      {single && <button className="shell-link" title="Assign an owner, adjust timing or record a decision" onClick={() => edit(single.instanceId)}>
        Edit plan<span className="sr"> for {group.label}</span>
      </button>}
    </div>
    {(expanded || printing) && <div className="plan-tasks">
      {rows.map(row => {
        const id = row.instanceId;
        return <div key={id} className="plan-task" {...dragTask(!single && row)}>
          <div className="flex">
            {!single && <input type="checkbox" checked={selected.has(id)} aria-label={'Select instance ' + id} onChange={e => select([id],e.target.checked)}/>}
            <strong>{row.checkId}</strong>
            <span>{[ReportModel.resultLabel(row), !single && row.severity, !single && row.effort && row.effort + ' effort'].filter(Boolean).join(' · ')}</span>
          </div>
          {!single && <strong>{row.setting}</strong>}
          {row.actionable && <p>{row.remediation || 'Review this check against the recommended configuration.'}</p>}
          {row.recommended && <p>Recommended · {row.recommended}</p>}
          {plan[id]?.ticket && <p>Ticket · {plan[id].ticket}</p>}
          <div className="flex">
            {row.actionable && <select aria-label={'Move ' + row.checkId} value={row.effectiveLane}
              onChange={e => move([id], {lane:e.target.value})}>
              {Object.entries(ReportPlan.sequence).map(([key,label]) => <option value={key} key={key}>{label}</option>)}
              <option value="reset">Reset timing</option>
            </select>}
            {!single && <button className="shell-link" onClick={() => edit(id)}>Edit plan or decision</button>}
            <button className="shell-link" onClick={() => openFinding(id,'finding',group.ids)}>View finding</button>
            <button className="shell-link" onClick={() => move([id],{hidden:!row.hidden})}>{row.hidden ? 'Restore' : 'Hide'}</button>
          </div>
        </div>;
      })}
      <button className="shell-link" onClick={() => copyText(ReportPlan.ticket(rows,plan))}>{single ? 'Copy task' : 'Copy group'}</button>
    </div>}
  </article>;
}

// Keep the legacy hideKey names in saved copies. Only display settings are
// migrated here. Coverage and investigation warnings are always shown.
const planDisplayGroups = {
  'Briefing': {
    'briefing-indicators':'Compromise check summary',
    'briefing-verdict':'Opening priority',
    'briefing-exposures':'Exposures',
    'briefing-actions':'Where to start',
    'briefing-coming-up':'Coming up',
    'briefing-stats':'Assessment overview',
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
function PlanVisibility({model, overrides, updateWork}) {
  const hidden = overrides.hiddenElements;
  const unknown = hidden.filter(key => !Object.values(planDisplayGroups).some(group => Object.hasOwn(group,key)));
  const count = (n, label) => n + ' ' + label + (n === 1 ? '' : 's');
  const setHidden = hiddenElements => updateWork({overrides:{...overrides,hiddenElements}});
  return <details className="card plan-visibility">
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
  const {query = '', lane = 'all', team = '', mode = 'open', layout = lane === 'all' ? 'board' : 'list', page = 0} = route;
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
  if (editor && !editor.isIndicator) return <PlanEditor key={editor.instanceId} {...props} row={editor}/>;
  const filter = patch => { setSelected(new Set()); navigate('actions',{...route,page:0,limits:{},...patch},true); };
  const select = (ids, checked) => {
    const next = new Set(selected);
    for (const id of ids) checked ? next.add(id) : next.delete(id);
    setSelected(next);
  };
  const scoped = route.ids && new Set(route.ids);
  const pool = mode === 'open' ? model.open : mode === 'elsewhere' ? model.elsewhere : model.findings;
  const available = pool.filter(row => (mode === 'hidden' ? row.hidden : !row.hidden) &&
    (!scoped || scoped.has(row.instanceId)) && (!team || ReportPlan.team(row) === team) &&
    [row.checkId, row.setting, row.domain, plan[row.instanceId]?.owner, plan[row.instanceId]?.ticket].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
  const board = layout === 'board' && mode === 'open';
  const expiring = model.decisions.filter(d => d.daysLeft).length;
  const laneHeads = {
    now:{icon:'bolt', hint:'Start immediately'},
    soon:{icon:'clock', hint:'Plan for the next cycle'},
    later:{icon:'calendar', hint:'Schedule when capacity allows'},
  };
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
  const printing = usePrinting();
  function groups(list, column) {
    const all = ReportBriefing.groups(list);
    const last = Math.max(0, Math.ceil(all.length / 30) - 1);
    const start = column || printing ? 0 : Math.min(last,page) * 30;
    const limit = printing ? printRows : column ? route.limits?.[column] || 6 : 30;
    return <>
      <div className="plan-groups">
        {all.slice(start,start+limit).map(group => <PlanGroup key={group.ids[0]} {...props} group={group}
          rows={group.ids.map(model.get)} {...{board, selected, select, move, drag}}/>)}
        {!list.length && <p>No matching checks.</p>}
      </div>
      {column && all.length > limit && <button className="shell-link plan-more" onClick={() => {
        revealed.current = all[limit].ids[0];
        navigate('actions',{...route,limits:{...route.limits,[column]:limit+25}},true);
      }}>
        Show {Math.min(25,all.length-limit)} more {all.length-limit === 1 ? 'group' : 'groups'} in {ReportPlan.sequence[column]} ({all.length-limit} remaining) <ShellIcon name="down" size={15}/>
      </button>}
      {!column && last > 0 && <div className="flex plan-pager">
        <button className="btn" disabled={!start} onClick={() => filter({page:start/30-1})}>Previous groups</button>
        <button className="btn" disabled={page>=last} onClick={() => filter({page:page+1})}>Next groups</button>
      </div>}
    </>;
  }
  const selectedIds = chosen.map(row => row.instanceId);
  // A run with only saved decisions has no Findings page to sit under.
  const nested = props.sections.pages.explore;
  const Heading = nested ? 'h2' : 'h1';
  return <section className="work-plan">
    {nested && <div className="ex-page">
      <FindingsTitle/>
      <FindingsTabs section="actions" choose={section => section !== 'actions' && navigate('explore',{section})}/>
    </div>}
    <div className="plan-heading">
      <div>
        <Heading>Remediation plan</Heading>
        <SpoEntry model={props.model} navigate={props.navigate}/>
        <SpoSavedWork {...props}/>
        <p>Open checks include failures, warnings and manual reviews. Assign owners and save a working copy to keep changes.</p>
      </div>
      <div className="plan-views" role="group" aria-label="Plan view">
        <button aria-pressed={board} onClick={() => filter({layout:'board',mode:'open',lane:'all'})}>Roadmap</button>
        <button aria-pressed={!board && mode !== 'decisions'} onClick={() => filter({layout:'list',mode:'open'})}>List</button>
        <button aria-pressed={mode === 'decisions'} onClick={() => filter({mode:'decisions'})}>Decisions ({model.decisions.length}){expiring > 0 && ' · ' + expiring + (expiring === 1 ? ' expires soon' : ' expire soon')}</button>
      </div>
    </div>
    {mode === 'decisions' ? <PlanDecisions {...props}/> : <>
      {scoped && route.title && <div className="flex">
        <strong>Priority · {route.title}</strong>
        <button className="shell-link" onClick={() => {setSelected(new Set()); navigate('actions',{},true);}}>Show full plan</button>
      </div>}
      <div className="flex plan-tools">
        <input type="search" aria-label="Find task, owner or check" placeholder="Find task, owner or check"
          value={query} onChange={e => filter({query:e.target.value})}/>
        <select aria-label="Plan scope" value={mode} onChange={e => filter({mode:e.target.value,layout:'list',lane:'all'})}>
          <option value="open">Open work</option><option value="all">All findings</option><option value="hidden">Hidden findings</option>
          {model.elsewhere.length > 0 && <option value="elsewhere">Other frameworks ({model.elsewhere.length})</option>}
        </select>
        <select aria-label="Suggested team" value={team} onChange={e => filter({team:e.target.value})}>
          <option value="">All teams</option>
          {[...new Set(model.findings.map(ReportPlan.team))].sort().map(name => <option key={name}>{name}</option>)}
        </select>
        <button className="shell-link" onClick={() => {setSelected(new Set());navigate('actions',{layout},true);}}>Reset filters</button>
      </div>
      {mode === 'elsewhere' && <p>
        These open checks map only to frameworks that were not chosen for this assessment, so they are not in the plan.
        It covers {briefNames(model.applicable)}. Critical checks and open Defender alerts always stay in the plan.
      </p>}
      {!board && mode === 'open' && <div className="tabs">
        {Object.entries({all:'All',...ReportPlan.sequence}).map(([id,label]) =>
          <button key={id} aria-pressed={lane === id} onClick={() => filter({lane:id})}>{label} ({available.filter(row => id === 'all' || row.effectiveLane === id).length})</button>)}
      </div>}
      <div className="flex plan-matches">
        <span role="status" id="plan-result-count">
          {briefCheckCount(rows.length)}{mode === 'open' && ' open'}{board && ' · Related checks share a card'}
          {chosen.length > 0 && <strong> · {chosen.length} selected</strong>}
        </span>
        <button className="shell-link" disabled={!rows.length} onClick={() => select(rows.map(r => r.instanceId),chosen.length !== rows.length)}>
          {rows.length && rows.length === chosen.length ? 'Clear selection' : 'Select all matching'}
        </button>
        <button ref={resultLink} aria-describedby="plan-result-count" className="shell-link" onClick={() => navigate('explore',{ids:rows.map(r => r.instanceId),title:'Plan results'})}>See matching checks</button>
        <button className="shell-link plan-export" disabled={!rows.length} onClick={() => ReportDelivery.save(ReportDelivery.fileName(model,'Selected-Tasks','.csv'),
          ReportDelivery.actionCsv(rows,plan),'text/csv;charset=utf-8')}>Export plan CSV ({rows.length})</button>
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
        return <section key={id} data-lane={id} aria-label={label}
          onDragOver={e => {if (drag.current) {e.preventDefault(); e.currentTarget.classList.add('drop-target');}}}
          onDragLeave={e => {if (!e.currentTarget.contains(e.relatedTarget)) e.currentTarget.classList.remove('drop-target');}}
          onDrop={e => {
            e.preventDefault();
            e.currentTarget.classList.remove('drop-target');
            if (drag.current) move([drag.current],{lane:id});
            drag.current=null;
          }}>
          <h2><button onClick={() => {
            setSelected(new Set());
            navigate('actions',{...route,layout:'list',lane:id,page:0});
          }}>
            <span className="lane-icon"><ShellIcon name={laneHeads[id].icon} size={20}/></span>
            <span className="lane-name"><strong>{label}</strong><small>{laneHeads[id].hint}</small></span>
            <span className="lane-count">{list.length}<span className="sr"> {list.length === 1 ? 'task' : 'tasks'} in List</span></span>
            <ShellIcon name="forward" size={16}/>
          </button></h2>
          {groups(list,id)}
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
