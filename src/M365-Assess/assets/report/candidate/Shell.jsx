/* global React, ReactDOM, ReportModel */
const { useState, useMemo, useRef, useEffect, useLayoutEffect, useCallback } = React;
const reportViews = Object.create(null);
reportViews.areas = model => PT_TILE_DEFS.map(({id, label}) => ({
  id, label, ids: model.findings.filter(row => ptTileHasCheck(id, row.checkId)).map(row => row.instanceId),
}));
const pageLabels = {
  briefing: 'Briefing', explore: 'Findings', actions: 'Actions',
  'conditional-access': 'Conditional Access', sharepoint: 'SharePoint', inventory: 'Inventory',
  'value-opportunity': 'Value Opportunity', 'secure-score': 'Secure Score', compliance: 'Compliance', changes: 'Changes', assessment: 'Details',
  guide: 'How to use this report',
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
  cloud: 'M7 19a5 5 0 0 1-.5-10 6 6 0 0 1 11.3 1.5A4.3 4.3 0 0 1 17.5 19z',
};

function ShellIcon({name, size = 18}) {
  return <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true" fill="none"
    stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
    <path d={iconPaths[name]}/>
  </svg>;
}

// A list shows one page at a time on screen, but paper has no Next button. Past this
// many rows an export is the better record, and laying them out would stall the browser.
const printRows = 1000;
// Rows that appear while a list completes itself for printing start out complete too.
let printStarted = false;
window.addEventListener('beforeprint', () => { printStarted = true; }, true);
window.addEventListener('afterprint', () => { printStarted = false; }, true);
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
  return usePrinting() && size ? {page:0, size:printRows} : {page, size};
}
function PrintLimit({total}) {
  return usePrinting() && total > printRows ? <p className="print-limit">This print has the first {printRows.toLocaleString()} of {total.toLocaleString()} rows. Export the list for the rest.</p> : null;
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
function TableWrap({className, region, boxed, children, ...rest}) {
  const own = useRef(null), ref = region || own;
  useLayoutEffect(() => {
    const wrap = ref.current, table = wrap.querySelector('table');
    const top = () => wrap.getBoundingClientRect().top;
    const lift = () => wrap.style.setProperty('--lift', wrap.hasAttribute('data-wide') ? Math.max(0, -top()) + 'px' : '0px');
    function measure() {
      // Borders only: clientWidth also drops the scroll bar, which would flip the answer back and forth.
      const wide = !!boxed || table.offsetWidth > wrap.offsetWidth - 2 * wrap.clientLeft + 1;
      if (wide !== wrap.hasAttribute('data-wide')) {
        // Resizing a column can add or remove the scroll area mid-table. Keep the same rows in view.
        const start = top(), above = wide ? -start : wrap.scrollTop;
        wrap.toggleAttribute('data-wide', wide);
        if (above > 0) {
          window.scrollBy(0, top() - (wide ? 0 : start - above));
          if (wide) wrap.scrollTop = above;
        }
      }
      lift();
    }
    measure();
    window.addEventListener('scroll', lift, {passive:true});
    const observer = window.ResizeObserver && new ResizeObserver(measure);
    observer?.observe(wrap);
    observer?.observe(table);
    return () => { window.removeEventListener('scroll', lift); observer?.disconnect(); };
  }, [boxed]);
  return <div {...rest} className={'table-wrap' + (className ? ' ' + className : '')} ref={ref}>{children}</div>;
}

const columnIds = ['status', 'finding', 'domain', 'controlId', 'checkId', 'sequence', 'severity', 'frameworks'];
const filterKeys = ['status', 'sequence', 'severity', 'framework', 'domain', 'profile', 'area', 'effort'];
const validStrings = values => Array.isArray(values)
  ? [...new Set(values.filter(v => typeof v === 'string' && v && v.length < 512))] : [];
// Inventory widths are kept per table: {users: {DisplayName: 240}}.
function inventoryWidths(saved) {
  const entries = value => value && typeof value === 'object' ? Object.entries(value) : [];
  return Object.fromEntries(entries(saved).filter(([id]) => /^[a-z]+$/.test(id)).map(([id, columns]) =>
    [id, Object.fromEntries(entries(columns).filter(([key, px]) => /^\$?[A-Za-z]+$/.test(key) && Number.isFinite(px) && px >= 32 && px <= 2000))]));
}
function tableSettings(saved = {}) {
  const colOrder = validStrings(saved?.colOrder).filter(id => columnIds.includes(id));
  const sort = saved?.sort;
  return {
    filters: Object.fromEntries(filterKeys.map(key => [key, validStrings(saved?.filters?.[key])])),
    sort: columnIds.includes(sort?.key) && ['asc', 'desc'].includes(sort?.dir) ? {key: sort.key, dir: sort.dir} : null,
    colWidths: Object.fromEntries(columnIds.flatMap(id => {
      const px = saved?.colWidths?.[id];
      return Number.isFinite(px) && px >= 32 && px <= 2000 ? [[id, px]] : [];
    })),
    inventoryWidths: inventoryWidths(saved?.inventoryWidths),
    colHidden: validStrings(saved?.colHidden ?? ['checkId', 'frameworks']).filter(id => columnIds.includes(id) && id !== 'finding'),
    colOrder: [...colOrder, ...columnIds.filter(id => !colOrder.includes(id))],
  };
}

function getPreferences(tenantId) {
  const savedCopy = window.REPORT_OVERRIDES?.preferences;
  if (savedCopy && window.REPORT_OVERRIDES?.copyKind === 'working') {
    return {
      ...tableSettings(savedCopy),
      mode:['system','dark','light','contrast'].includes(savedCopy.mode) ? savedCopy.mode : appearance.initial.mode,
      density:savedCopy.density === 'comfort' ? 'comfort' : 'compact',
      scale:['normal','large','xlarge'].includes(savedCopy.scale) ? savedCopy.scale : 'normal',
    };
  }
  const parse = key => {
    try { return JSON.parse(appearance.read(key)); } catch { return null; }
  };
  const old = key => tenantId ? parse(key + '-' + tenantId) : null;
  return {
    ...appearance.initial,
    ...tableSettings(old('report-table') || {
      filters: old('m365-filters'), colOrder: old('m365-col-order'),
      colWidths: old('m365-col-widths'), sort: old('m365-findings-sort'),
    }),
  };
}

function usePreferences(tenantId) {
  const [preferences, update] = useState(() => getPreferences(tenantId));
  const [temporary, setTemporary] = useState(false);
  const changed = useRef(false);
  const savedMode = useRef(preferences.mode);
  const setPreferences = useCallback(next => {
    changed.current = true;
    update(prev => ({...prev, ...(typeof next === 'function' ? next(prev) : next)}));
  }, []);
  useLayoutEffect(() => {
    appearance.apply(preferences);
    if (!changed.current) return;
    const {mode, density, scale} = preferences;
    // Sorting a table also lands here. Save the theme only once it is picked, so
    // the report's own default is not recorded as the viewer's choice.
    const picked = mode !== savedMode.current;
    savedMode.current = mode;
    const saved = [
      !picked || appearance.store('report-appearance', mode),
      appearance.store('report-density', density),
      appearance.store('report-scale', scale),
      !tenantId || appearance.store('report-table-' + tenantId, JSON.stringify(tableSettings(preferences))),
    ];
    setTemporary(!saved.every(Boolean));
  }, [preferences, tenantId]);
  return {preferences, setPreferences, temporary};
}

function AppearancePanel({preferences, setPreferences, temporary}) {
  const field = (label, key, options) => <label className="display-option">{label}
    <select aria-label={label} value={preferences[key]} onChange={e => setPreferences({[key]: e.target.value})}>
      {Object.entries(options).map(([id, text]) => <option key={id} value={id}>{text}</option>)}
    </select>
  </label>;
  return <>
    <h2>Appearance and preferences</h2>
    {field('Appearance', 'mode', {light:'Light', dark:'Dark', system:'System', contrast:'High contrast'})}
    {field('Density', 'density', {compact:'Compact', comfort:'Comfortable'})}
    {field('Text size', 'scale', {normal:'Normal', large:'Large', xlarge:'Extra large'})}
    <button className="btn" onClick={() => setPreferences(appearance.defaults)}>Reset appearance</button>
    {temporary && <p role="status">Browser storage is blocked. Changes apply until you close this report.</p>}
  </>;
}

// Native modal behavior keeps background content inert. The keyboard loop also
// covers environments that implement dialog display without native focus trapping.
function ReportDialog({name, close, children, drawer = false, wide = false}) {
  const dialog = useRef(null);
  useLayoutEffect(() => {
    const el = dialog.current;
    if (el.showModal) el.showModal();
    else el.setAttribute('open', '');
    (el.querySelector('[data-initial-focus]') || el.querySelector('button')).focus();
    return () => el.close?.();
  }, []);
  function keyboard(e) {
    if (e.key === 'Escape') { e.preventDefault(); close(); return; }
    if (e.key !== 'Tab') return;
    const nodes = [...dialog.current.querySelectorAll('button, a[href], input, select, textarea, summary, [tabindex]')]
      .filter(el => el.tabIndex >= 0 && !el.disabled && !el.closest('[hidden], [inert]') && el.getClientRects().length);
    if (!nodes.length) return;
    const index = nodes.indexOf(document.activeElement);
    if (index === -1 || (e.shiftKey ? index === 0 : index === nodes.length - 1)) {
      e.preventDefault();
      nodes[e.shiftKey ? nodes.length - 1 : 0].focus();
    }
  }
  return <dialog ref={dialog} className={'shell-dialog' + (drawer ? ' drawer' : '') + (wide ? ' wide' : '')}
    aria-label={name} aria-modal="true" onKeyDown={keyboard} onCancel={e => { e.preventDefault(); close(); }}
    onClick={e => { if (e.target === dialog.current) close(); }}>
    <div className="dialog-inner">
      <button aria-label="Close" className="icon-button dialog-close" onClick={close}><ShellIcon name="close"/></button>
      {children}
    </div>
  </dialog>;
}
