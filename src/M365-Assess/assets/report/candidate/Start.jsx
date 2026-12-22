// Pick the roomiest header layout that fits. A window width alone cannot tell: the company
// name, logo, number of pages and text size all change what the row needs.
function fitHeader(row) {
  const name = row.querySelector('.company-name');
  const fits = () => {
    if (row.scrollWidth > row.clientWidth + 1) return false;
    // Two lines are fine. Cutting the name short is not, unless it is already at full width.
    return !name || name.scrollHeight <= name.clientHeight + 1 ||
      name.offsetWidth >= parseFloat(getComputedStyle(name).maxWidth) - 1;
  };
  delete row.dataset.fit;
  for (const step of ['tight', 'compact', 'stacked']) {
    if (fits()) return;
    row.dataset.fit = step;
  }
}

// A list of links behind a button. It closes on a choice, on Escape and when focus or a click leaves it.
function NavMenu({label, items, current, link}) {
  const [open, setOpen] = useState(false);
  const menu = useRef(null);
  useEffect(() => {
    if (!open) return;
    const outside = e => { if (!menu.current.contains(e.target)) setOpen(false); };
    document.addEventListener('pointerdown', outside);
    return () => document.removeEventListener('pointerdown', outside);
  }, [open]);
  return <div className="nav-menu" ref={menu}
    onKeyDown={e => {
      if (e.key !== 'Escape' || !open) return;
      e.preventDefault();
      setOpen(false);
      menu.current.querySelector('button').focus();
    }}
    onBlur={e => { if (e.relatedTarget && !menu.current.contains(e.relatedTarget)) setOpen(false); }}>
    <button aria-expanded={open} aria-controls="nav-menu-list" aria-current={items.some(current) ? 'true' : undefined}
      onClick={() => setOpen(!open)}>{label}<ShellIcon name="down" size={14}/></button>
    <ul id="nav-menu-list" hidden={!open}>
      {items.map(item => <li key={item.label}><a {...link(item, () => setOpen(false))}>
        <strong>{item.label}</strong><small>{item.text}</small></a></li>)}
    </ul>
  </div>;
}

function ReportHeader(props) {
  const {route, navigate, showPanel, model} = props;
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
  const isCurrent = ({view, tab}) => route.view === view &&
    (tab ? route.tab === tab : !tenantPages.some(item => item.view === view && item.tab && item.tab === route.tab));
  const pageLink = (item, done) => ({
    href: '#' + (item.tab || item.view),
    'aria-current': isCurrent(item) ? 'page' : item.also === route.view ? 'true' : undefined,
    onClick: e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      done?.();
      navigate(item.view, item.tab && {tab:item.tab});
    },
  });
  return <header className="masthead">
    <a className="skip-content" href="#report-content" onClick={e => {
      e.preventDefault(); document.getElementById('report-content').focus();
    }}>Skip to report</a>
    <div className="shell-wrap nav-layout" ref={row}>
      <div className="brand">
        {reportLogo ? <img className="company-logo report-logo" src={reportLogo} alt={company || 'Company logo'} title={company || undefined}/> : <>
          {logo && <img width="28" height="28" src={logo.href} alt=""/>}
          {companyLogo && <img className="company-logo" src={companyLogo} alt=""/>}
          <strong className={company ? 'company-name' : undefined} title={company || undefined}>
            {logo ? logo.dataset.brand : company || 'Assessment'}</strong>
        </>}
      </div>
      <nav aria-label="Report navigation">
        {menu.map(item => item.items ? <NavMenu key={item.label} {...item} current={isCurrent} link={pageLink}/>
          : <a key={item.view} {...pageLink(item)}>{item.label}</a>)}
      </nav>
      <div className="shell-tools">
        <a className="icon-button guide-link" title={pageLabels.guide} {...pageLink({view:'guide'})}>
          <ShellIcon name="verify"/><span>How to use</span></a>
        <button className="icon-button" onClick={() => showPanel('search')} aria-label="Search the report"
          title="Search the report (Ctrl K or /)" aria-keyshortcuts="Control+k Meta+k /">
          <ShellIcon name="search"/><kbd>Search</kbd>
        </button>
        <button className="icon-button" onClick={() => showPanel('preferences')}
          aria-label="Appearance and preferences" title="Appearance and preferences"><ShellIcon name="settings"/></button>
        <a className="icon-button" aria-label={pageLabels.assessment} title="Details: what was collected, permissions and source tables"
          {...pageLink({view:'assessment'})}><ShellIcon name="records"/></a>
        <button className="btn primary" onClick={() => showPanel('export')}><ShellIcon name="download" size={16}/> <span>Export</span></button>
      </div>
    </div>
  </header>;
}

// Written by Export-M365RedactedReport. Counts here can differ from the original report,
// so the reason stands on every page and on paper.
function RedactionNotice({names, decisions}) {
  return <p className="copy-label" role="note">
    Names of the organization, accounts, groups, apps and domains are left out of this copy, as are source records, notes and history. Values that could name one show as Withheld.
    {names > 0 && ' ' + names + (names === 1 ? ' check shows' : ' checks show') + ' a general name for the same reason.'}
    {decisions > 0 && ' ' + decisions + (decisions === 1 ? ' check had an accepted risk or attestation and counts' : ' checks had an accepted risk or attestation and count') + ' as open here.'}
  </p>;
}

function ReportApp() {
  const work = useReportWork();
  const {model} = work;
  const tenant = model.data.tenant?.[0] || {};
  const prefs = usePreferences(tenant.TenantId || model.data.assessmentDecisions?.tenantId);
  const nav = useReportNavigation(model);
  usePrintLayout(model);
  const {route, navigate, canGoBack, back, close} = nav;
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
    setPanel({kind, value});
  }, []);
  function dismiss() {
    ReactDOM.flushSync(() => setPanel(null));
    returnFocus.current?.();
  }
  useLayoutEffect(() => {
    function shortcut(e) {
      if (e.defaultPrevented || e.altKey || e.isComposing || e.repeat || panel || row ||
          e.target.closest?.('input, textarea, select, [contenteditable], [role=textbox], dialog')) return;
      if (e.key === '/' || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k')) {
        e.preventDefault();
        showPanel('search');
      }
    }
    window.addEventListener('keydown', shortcut);
    return () => window.removeEventListener('keydown', shortcut);
  }, [row, panel, showPanel]);
  useEffect(() => {
    document.title = pageLabels[route.view] + ' · ' + reportTitle;
    if (route.anchor) document.getElementById(route.anchor)?.scrollIntoView?.({block:'start'});
  }, [route]);
  useLayoutEffect(() => { setPanel(null); }, [route]);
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
    } catch { showPanel('copy', String(text)); }
  }, [notify, showPanel]);
  const props = {...work, ...nav, ...prefs, sections:reportSections(model), copyText, notify};
  const boundary = ReportDelivery.boundary(model);
  // "Full" is the default -ReportMode, not the assessment's scope. Beside the title it
  // reads as "everything was assessed", so say what the file holds instead.
  const contents = boundary.privateRun ? 'Source records embedded' : boundary.lightweight ? 'Lightweight report' : '';
  const partial = model.collection.sections.label;
  const workbook = boundary.files.find(a => a.kind === 'workbook' && a.availability === 'Available');
  if (workbook) props.onWorkbook = () => ReportDelivery.original(workbook).catch(() => notify('Cannot verify the original workbook.'));
  const selectTab = tab => nav.openFinding(row.instanceId, tab, route.drawerIds);
  const copyLink = (tab = route.drawerTab) => copyText(location.href.split('#')[0] + findingHash(model, row, tab));
  const toast = <div role="status" className="shell-toast">{message}</div>;
  return <>
    <ReportHeader {...props} showPanel={showPanel}/>
    <main className="shell-wrap" id="report-content" tabIndex="-1" aria-label={pageLabels[route.view]}>
      <div className="report-context">
        <div className="flex">
          {canGoBack && !row && <button className="shell-link" onClick={back}><ShellIcon name="back" size={15}/>Back</button>}
          {!model.data.whiteLabel && <>
            {tenant.OrgDisplayName && <strong>{tenant.OrgDisplayName}</strong>}
            <span className="report-title">Microsoft 365 security assessment{boundary.lightweight && ' · Lightweight'}</span>
          </>}
          {partial && <button className="shell-link run-scope" data-print="" onClick={() => navigate('assessment',{tab:'collection'})}>
            {partial}<span className="sr"> · Review sections</span>
          </button>}
          {!boundary.blocked && <span className="report-sensitivity">
            <ShellIcon name="lock" size={14}/>{model.data.redacted ? 'Redacted copy' : 'Contains sensitive assessment data'}
          </span>}
          {scope?.quickScan && <strong className="quick-scan">Quick Scan · Critical and high severity only</strong>}
        </div>
        <div className="flex report-meta">
          {!isNaN(timestamp.valueOf()) && <time dateTime={timestamp.toISOString()}>
            <ShellIcon size={15} name="clock"/> {timestamp.toLocaleDateString(undefined, {year:'numeric', month:'short', day:'numeric'})} · {timestamp.toLocaleTimeString()}
          </time>}
        </div>
      </div>
      {boundary.blocked && <div className="private-warning" role="alert">Unverified private content detected. Do not distribute this report. Embedded sources and file copies are disabled.</div>}
      {model.data.redacted && <RedactionNotice {...model.data.redacted}/>}
      {window.REPORT_OVERRIDES?.copyKind && <div className="copy-label">
        {window.REPORT_OVERRIDES.copyKind === 'working' ? 'Working copy' : 'Shared copy'} · Hashes refer to the original assessment.</div>}
      {work.warning && <p className="shell-warning" role="alert">{work.warning}</p>}
      {route.choices ? <FindingChoices {...props}/> : <View key={route.view} {...props}/>}
    </main>
    <footer className="shell-wrap report-footer">
      <span><ShellIcon name="lock" size={14}/> Private · Offline{contents && ' · ' + contents}</span>
      <button className="shell-link" onClick={() => navigate('assessment')}>Assessment details <ShellIcon name="forward" size={15}/></button>
    </footer>
    {row && <ReportDialog drawer name={row.setting || row.checkId || 'Finding'} close={close}>
      <Finding {...props} row={row} tab={route.drawerTab} ids={route.drawerIds || []} selectTab={selectTab} copyLink={copyLink}/>
      {toast}
    </ReportDialog>}
    {panel && <ReportDialog name={({search:'Search the report', preferences:'Appearance and preferences', copy:'Copy manually', export:'Export report'})[panel.kind]}
      close={dismiss} wide={panel.kind === 'export'}>
      {panel.kind === 'search' && <ReportSearch {...props} dismiss={dismiss}/>}
      {panel.kind === 'export' && <ExportPanel {...props}/>}
      {panel.kind === 'preferences' && <AppearancePanel {...prefs}/>}
      {panel.kind === 'copy' && <>
        <h2>Copy manually</h2>
        <p>Your browser blocked clipboard access. Select this text and copy it.</p>
        <textarea data-initial-focus readOnly rows="6" aria-label="Text to copy" value={panel.value} onFocus={e => e.target.select()}/>
      </>}
    </ReportDialog>}
    {!row && toast}
  </>;
}

ReactDOM.createRoot(document.getElementById('root')).render(<ReportApp/>);
