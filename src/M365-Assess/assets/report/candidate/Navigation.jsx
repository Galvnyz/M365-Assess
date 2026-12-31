const oldSections = {
  brief: 'briefing', overview: 'briefing', posture: 'briefing', scoring: 'briefing',
  'critical-exposure': 'briefing', 'compromise-indicators': 'briefing',
  findings: 'explore', 'findings-anchor': 'explore', identity: 'explore',
  roadmap: 'actions', 'roadmap-now': 'actions', 'roadmap-next': 'actions', 'roadmap-later': 'actions',
  frameworks: 'compliance', appendix: 'assessment', permissions: 'assessment',
  'identity-intune': 'assessment', 'identity-sharepoint': 'assessment',
  'identity-ad': 'assessment', 'identity-email': 'assessment', decisions: 'assessment',
  'outside-access': 'inventory', 'ai-agents': 'inventory',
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
  const {data, findings, decisions} = model;
  const usable = src => src?.readable && src.rowCount > 0 &&
    (src.canAttach || ReportAssessment.tableFor(model, src).rows?.length);
  const inventory = inventoryDatasets.map(set => ({set, src:(set.files || [set.file]).map(file => ReportInventory.source(model, file)).find(usable)}))
    .filter(({set, src}) => src && (!set.joined || ReportOutside.build(model).length) && (!set.onlyWithRows || ReportInventory.count(model, src, set.keep)));
  const spo = SharePointReview.sources(model).filter(({src, error}) => !error && usable(src));
  const spoChanges = spo.some(({src}) => src.fileName === SharePointReview.names[2]);
  const {src, policies} = CaAnalysis.inventory(model);
  const drift = data.reportExtras?.schemaVersion === '1.0' && data.reportExtras.drift;
  const visible = {
    briefing: true,
    actions: findings.length || decisions.length,
    explore: findings.length,
    // A redacted copy has no policies. Zero records would read as a result.
    'conditional-access': !data.redacted && (policies.length || (Array.isArray(data.ca) && data.ca.length) ||
      (usable(src) && src.canAttach && !src.embedded && src.headers.includes('PolicyDetails')) ||
      recordedZeroPolicies(model, src)),
    sharepoint: spo.length,
    inventory: inventory.length,
    'value-opportunity': ReportValue.read(model),
    'secure-score': ReportSecureScore.read(model) || ReportSecureScore.differences(model).length,
    compliance: findings.some(row => ReportCompliance.memberships(row).length),
    changes: spoChanges || ReportInventoryChanges.index(model)?.any || (!drift?.unsupported && Array.isArray(drift?.changes)) ||
      (data.trendOptIn === true && Array.isArray(data.trendData) && data.trendData.length >= 2),
    assessment: true,
    guide: true,
  };
  const pages = Object.fromEntries(Object.entries(pageLabels).filter(([id]) => visible[id]));
  const sections = {pages, inventory, spo, spoChanges};
  sectionsByModel.set(model, sections);
  return sections;
}

// The menu stays at five entries. Actions is a tab on Findings, and the pages that show what
// the tenant holds share one menu. A page that would be alone in a group gets the entry itself.
const tenantPages = [
  {view:'conditional-access', text:'Sign-in policies and who they cover'},
  {view:'sharepoint', text:'Sites, sharing and broad access'},
  {view:'inventory', text:'Users, groups, devices, mailboxes and apps'},
  {view:'inventory', tab:'outside-access', label:'Outside access', text:'Guests, partners and apps from outside'},
  {view:'inventory', tab:'ai-agents', label:'AI agents', text:'What they can reach and who is responsible'},
  {view:'value-opportunity', text:'Licensed features that are not in use'},
  {view:'secure-score', text:'What Microsoft measures on devices and in Active Directory'},
];
const tenantItems = ({pages, inventory}) => tenantPages
  .filter(({view, tab}) => pages[view] && (!tab || inventory.some(({set}) => set.id === tab)))
  .map(item => ({label:pages[item.view], ...item}));
function reportMenu(sections) {
  const {pages} = sections;
  const page = view => pages[view] && {view, label:pages[view]};
  const tenant = tenantItems(sections);
  return [
    page('briefing'),
    pages.explore ? {...page('explore'), also:'actions'} : page('actions'),
    tenant.length > 1 ? {label:'Tenant', items:tenant} : tenant[0],
    page('compliance'),
    page('changes'),
  ].filter(Boolean);
}

function parseReportHash(model) {
  const {pages} = reportSections(model);
  const start = model.data.reportExtras?.run?.compact && pages.explore ? 'explore' : 'briefing';
  const [raw, query] = location.hash.slice(1).split('?');
  const [name, token, segment] = raw.split('/');
  const params = new URLSearchParams(query);
  const legacy = Object.hasOwn(oldSections, name);
  const requested = Object.hasOwn(pageLabels, name) ? name : legacy ? oldSections[name] : start;
  const view = Object.hasOwn(pages, requested) ? requested : start;
  const route = {view};
  if (requested !== view) route.redirect = true;
  else if (legacy) route.anchor = name;
  if (name.startsWith('roadmap-')) route.lane = name === 'roadmap-next' ? 'soon' : name.slice(8);
  if (['permissions','decisions','outside-access','ai-agents'].includes(name)) route.tab = name;
  if (name.startsWith('identity-') || name === 'appendix') route.tab = 'tenant';
  const direct = ['check','evidence','instance'].includes(name);
  if (!direct && !params.has('check') && !name.startsWith('finding-row-')) return route;
  if (direct || name.startsWith('finding-row-')) route.view = pages.explore ? 'explore' : start;
  let id;
  try { id = direct ? decodeURIComponent(token || '') : params.get('check'); } catch { id = ''; }
  const tab = name === 'evidence' ? 'evidence' : segment || params.get('tab');
  const exact = (name === 'instance' || !direct) && model.get(id);
  const rows = name.startsWith('finding-row-')
    ? model.findings.filter(row => name === 'finding-row-' + row.checkId?.replace(/[^a-zA-Z0-9]/g, '-'))
    : exact ? [exact] : name === 'instance' || !id ? [] : model.byCheck(id);
  if (rows.length === 1) return {...route, drawer: rows[0].instanceId, drawerTab: reportTabs.includes(tab) ? tab : 'finding'};
  return {...route, view: pages.explore ? 'explore' : start, choices: rows.map(row => row.instanceId)};
}

function rememberFocus() {
  const active = document.activeElement;
  const elements = () => [...document.querySelectorAll('button,a[href],input,select,summary,[tabindex]')];
  const index = elements().indexOf(active);
  return () => {
    const candidate = active?.isConnected ? active : elements()[index];
    if (candidate && candidate.tagName === active.tagName && candidate.textContent === active.textContent) {
      candidate.focus({preventScroll:true});
    } else document.getElementById('report-content')?.focus({preventScroll:true});
  };
}

// The address contains only a view or stable check reference. Browser history
// stores an index, never a search term, filter, or source value. Rich navigation
// state lives only as long as this report is open.
function useReportNavigation(model) {
  const [route, setRoute] = useState(() => parseReportHash(model));
  const entries = useRef([{route}]);
  const at = useRef(0);
  const pending = useRef(null);
  const historyOk = useRef(true);
  const current = () => entries.current[at.current];
  const stash = () => Object.assign(current(), {focus: rememberFocus(), y: window.scrollY});
  const address = r => r.drawer ? findingHash(model, model.get(r.drawer), r.drawerTab) : '#' + r.view;
  const initialAddress = r => r.redirect || !location.hash ? address(r) : location.hash;
  function write(replace, hash) {
    try {
      history[replace ? 'replaceState' : 'pushState']({reportPage: at.current}, '', hash);
      current().hash = location.hash;
    } catch {
      // Some file: origins reject History API URL writes even for fragments.
      // Change the fragment first, then annotate that entry without a URL.
      try {
        if (location.hash !== hash) {
          if (replace) location.replace(hash);
          else location.hash = hash;
        } else if (!replace) history.pushState(null, '');
        history.replaceState({reportPage: at.current}, '');
        current().hash = location.hash;
      } catch { historyOk.current = false; }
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
      if (Number.isInteger(index) && entries.current[index]?.hash === location.hash) restore(index);
      else {
        const next = {route: parseReportHash(model)};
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
    if (!next || (route.drawer && !next.focus)) return;
    if (next.focus) next.focus();
    else document.getElementById('report-content')?.focus({preventScroll:true});
    if (next.y !== undefined && next.y !== window.scrollY) window.scrollTo(0, next.y);
  }, [route]);

  function navigate(view, state = {}, replace = false) {
    if (!Object.hasOwn(reportSections(model).pages, view)) return;
    const next = {route: {...state, view}};
    if (replace) entries.current[at.current] = next;
    else {
      stash();
      entries.current.splice(++at.current, Infinity, next);
    }
    if (!replace || view !== route.view) pending.current = {y: 0};
    write(replace, address(next.route));
    setRoute(next.route);
  }
  function back() {
    if (!at.current) return;
    if (historyOk.current) history.back();
    else { stash(); restore(at.current - 1); }
  }
  function openFinding(id, tab = 'finding', ids = []) {
    if (!model.get(id)) return;
    navigate(route.view, {...route, drawer: id, drawerTab: reportTabs.includes(tab) ? tab : 'finding', drawerIds: ids}, !!route.drawer);
  }
  function close() {
    if (at.current) back();
    else navigate(route.view, {}, true);
  }
  return {route, navigate, openFinding, back, close, canGoBack: at.current > 0};
}
