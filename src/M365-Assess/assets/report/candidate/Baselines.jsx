// CIS device benchmarks compared with Intune policies. The scores come from the
// checks, so every report has them. The recommendations are a source table.
const ReportBaselines = (() => {
  const benchmarks = [
    ['Windows 11', [['001','Level 1'],['002','Level 2'],['003','BitLocker']]],
    ['Defender Antivirus', [['004','Level 1'],['005','Level 2']]],
    ['Microsoft Edge', [['006','Level 1'],['007','Level 2']]],
    ['Microsoft Office', [['008','Level 1'],['009','Level 2']]],
  ];
  const set = {id:'baselines', label:'Baseline recommendations', file:'15o-Intune-Baseline-Detail.csv', section:'Intune'};
  const wrong = status => status === 'Fail' || status === 'Warning';
  const shows = {fix:wrong, review:status => status === 'Review'};
  const showLabels = {fix:'To fix', review:'Not confirmed'};
  function counts(row) {
    const {Benchmark:benchmark = '', Passed, OtherValue, Disagree, NotConfirmed, Total} = ReportEvidence.details(row).raw || {};
    if (![Passed, OtherValue, Disagree, NotConfirmed].every(Number.isInteger) || !(Total > 0)) return null;
    return {benchmark, total:Total, fix:OtherValue + Disagree, review:NotConfirmed, pass:Passed, percent:Math.floor(100 * Passed / Total),
      outcomes:{Pass:Passed, Fail:OtherValue, Warning:Disagree, Review:NotConfirmed}};
  }
  // One entry per benchmark that this run has a result for. A redacted copy has
  // the results as findings, but neither the counts nor the settings.
  function groups(model) {
    if (model.data.redacted) return [];
    return benchmarks.map(([name, profiles]) => {
      const found = profiles.flatMap(([number, label]) => {
        const id = 'INTUNE-BASELINE-' + number;
        const row = model.findings.find(item => item.checkId?.replace(/\.\d+$/, '') === id);
        return row ? [{id, label, name:name + ' ' + label, row, stats:counts(row)}] : [];
      });
      return {name, benchmark:found.find(item => item.stats)?.stats.benchmark || '', profiles:found};
    }).filter(group => group.profiles.length);
  }
  return {set, shows, showLabels, groups, counts};
})();

const baselineColumns = [
  {key:'Recommendation', label:'CIS ID'},
  {key:'Title', label:'Setting'},
  {key:'Status', label:'Result', render:r => <strong data-result={r.Status}>{ReportModel.statusLabel(r.Status)}</strong>},
  {key:'CurrentValue', label:'Current value'},
  {key:'Policies', label:'Policies'},
  {key:'Section', label:'Section'},
  {key:'Benchmark', label:'Benchmark', hidden:true},
  {key:'Profile', label:'Profile', hidden:true},
  {key:'Reason', label:'Reason', hidden:true},
  {key:'SettingId', label:'Setting ID', hidden:true},
];
const baselineFacets = ['Benchmark','Profile','Section','Status'].map(key => baselineColumns.find(c => c.key === key));

function BaselineScores({groups, picked, show, open}) {
  return <div className="card cmp-list">
    <div className="cmp-grid cmp-head" aria-hidden="true">
      <span>Profile</span><span>Settings</span><span>To fix</span><span>Not confirmed</span><span>Set as recommended</span>
    </div>
    {groups.map(({name, benchmark, profiles}) => <React.Fragment key={name}>
      <h3 className="cmp-benchmark">{name}{benchmark && <small className="muted">{benchmark}</small>}</h3>
      {profiles.map(({id, label, name:full, row, stats}) => <div key={id} className="cmp-grid" data-picked={picked === id || undefined}>
        <button className="cmp-link cmp-name" onClick={() => open(id)}>{label}</button>
        {stats ? <>
          {[['', stats.total, 'settings'], ['fix', stats.fix, 'to fix'], ['review', stats.review, 'not confirmed']].map(([key, count, unit]) =>
            <button key={unit} className="cmp-link cmp-count" disabled={!count} aria-label={full + ' · ' + count + ' ' + unit}
              aria-pressed={picked === id && (show || '') === key} onClick={() => open(id, key)}>
              {count}<span className="cmp-narrow"> {unit}</span></button>)}
          <div className="cmp-chart"><ComplianceDistribution stats={stats}/>
            <span className="cmp-rate"><strong>{stats.percent}%</strong><small className="muted">{stats.pass} of {stats.total}</small></span></div>
        </> : <span className="muted cmp-nodata">{ReportModel.resultLabel(row)}</span>}
      </div>)}
    </React.Fragment>)}
  </div>;
}

function ComplianceBaselines({model, scope, update, navigate, preferences, setPreferences}) {
  const [revision, refresh] = React.useReducer(n => n + 1, 0);
  const {set, shows, showLabels} = ReportBaselines;
  const groups = React.useMemo(() => ReportBaselines.groups(model), [model]);
  const src = ReportInventory.source(model, set.file);
  const {rows:all, local, error} = React.useMemo(() => ReportInventory.records(model, src), [model.data, src?.sourceId, revision]);
  const picked = groups.flatMap(group => group.profiles).find(item => item.id === scope.check);
  const show = picked && Object.hasOwn(shows, scope.show) ? scope.show : '';
  const rows = React.useMemo(() => picked ? all?.filter(row => row.BaselineCheckId === picked.id && (!show || shows[show](row.Status))) : all,
    [all, picked?.id, show]);
  const open = (check, key) => update({check, show:key || undefined});
  // The list is below the scores, so a choice there brings it into view.
  const heading = React.useRef(null);
  React.useEffect(() => {
    if (!picked) return;
    heading.current?.scrollIntoView?.({block:'start'});
    heading.current?.focus({preventScroll:true});
  }, [picked?.id, show]);
  return <>
    <p className="muted">Assigned Intune policies compared with the CIS benchmarks, one setting at a time. “Not confirmed” means that no assigned policy
      sets it: Group Policy, a script, an older Intune profile type or the Windows default still can.</p>
    <BaselineScores {...{groups, show, open}} picked={picked?.id}/>
    <div className="assess inv">
      <div className="inv-review-head">
        <h2 ref={heading} tabIndex={-1}>{picked ? picked.name + (show ? ' · ' + showLabels[show] : '') : 'All settings'}</h2>
        {picked && <button className="shell-link" onClick={() => update({check:undefined, show:undefined})}>Show all benchmarks</button>}
      </div>
      {rows ? <InventoryTable key={(picked?.id || '') + show} id="baselines" title="Device baselines" {...{rows, src, navigate, preferences, setPreferences}}
        columns={baselineColumns} facets={picked ? baselineFacets.slice(-2) : baselineFacets}/>
        : <InventorySource {...{model, set, src, local, error, refresh}}/>}
    </div>
  </>;
}
