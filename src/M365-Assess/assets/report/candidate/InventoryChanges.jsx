// Who and what is new since the baseline (#1461). The comparison is made during the run,
// where both lists are complete. This page only filters it, and never guesses that
// something is gone because it is missing from a list that was not read in full.
const ReportInventoryChanges = (() => {
  const cache = new WeakMap();
  const fields = {
    Assignment:'Assignment', Type:'Type', Scope:'Limited to', Enabled:'Turned on', ApplicationPermissions:'Permissions for the whole organization',
    DelegatedPermissions:'Permissions on behalf of every user', DirectoryRoles:'Admin roles', ForwardsTo:'Forwards to', KeepsCopy:'Mailbox keeps a copy',
    Status:'Status', Settings:'Settings', Grants:'Trust', UserType:'Account type', SignInName:'Sign-in name', Source:'Source',
    Invitation:'Invitation', Compliance:'Compliance', User:'User', OperatingSystem:'Operating system',
  };
  const lists = ['ApplicationPermissions', 'DelegatedPermissions', 'DirectoryRoles', 'Grants'];
  const text = ReportChanges.text;
  const field = key => Object.hasOwn(fields, key) ? fields[key] : 'Other';
  const split = value => text(value).split(';').map(part => part.trim()).filter(Boolean);
  // A long permission list is hard to compare by eye, so a change names only the difference.
  function describe({change}, detail) {
    if (change === 'Added') return text(detail.after);
    if (change === 'Removed') return text(detail.before);
    if (!lists.includes(detail.field)) return (text(detail.before) || 'Empty') + ' → ' + (text(detail.after) || 'Empty');
    const before = split(detail.before), after = split(detail.after);
    const gained = after.filter(item => !before.includes(item)), lost = before.filter(item => !after.includes(item));
    return [gained.length && 'New: ' + gained.join(', '), lost.length && 'Gone: ' + lost.join(', ')].filter(Boolean).join('. ');
  }
  function index(model) {
    if (cache.has(model)) return cache.get(model);
    const extras = model.data.reportExtras;
    const data = extras?.schemaVersion === '1.0' ? extras.inventoryChanges : null;
    const result = data && Array.isArray(data.areas) && Array.isArray(data.changes)
      ? {areas:data.areas, all:data.changes, omitted:Number(data.omitted) || 0, any:data.areas.some(area => area.compared)} : null;
    cache.set(model, result);
    return result;
  }
  function select(source, route) {
    const query = (route.itemQuery || '').trim().toLowerCase();
    return source.all.filter(row => (!route.itemArea || row.area === route.itemArea) &&
      (!query || [row.name, row.id, row.access, row.what, row.risk, ...[].concat(row.details || []).flatMap(d => [d.before, d.after])]
        .some(value => text(value).toLowerCase().includes(query))));
  }
  function csv(rows, areas) {
    const label = key => areas.find(area => area.key === key)?.label || key;
    const quote = cell => {
      const raw = text(cell);
      return '"' + (/^[\t\r\n]|^\s*[=+@-]/.test(raw) ? "'" + raw : raw).replace(/"/g, '""') + '"';
    };
    return [['List', 'Change', 'Risk', 'WhatChanged', 'Name', 'Id', 'Access', 'Details'],
      ...rows.map(row => [label(row.area), row.change, row.risk, row.what, row.name, row.id, row.access,
        [].concat(row.details || []).map(d => field(d.field) + ': ' + describe(row, d)).join(' | ')])]
      .map(cells => cells.map(quote).join(',')).join('\r\n');
  }
  return {index, select, csv, field, describe};
})();

function InventoryChangeNotes({areas}) {
  const quiet = areas.filter(area => area.compared && !(area.added + area.removed + area.changed)).map(area => area.label);
  const reasons = new Map();
  for (const area of areas) if (!area.compared) reasons.set(area.reason, [...(reasons.get(area.reason) || []), area.label]);
  return <>
    {quiet.length > 0 && <p>No changes: {quiet.join(', ')}.</p>}
    {[...reasons].map(([reason, labels]) => <p key={reason} role="note">
      Not compared: {labels.join(', ')}. {reason}{reason === 'The baseline has no lists'
        ? '. It was saved by an older version. The next comparison will have them.'
        : /^(Not complete|Empty)/.test(reason) ? ', so anything missing may only be unread.' : '.'}
    </p>)}
  </>;
}

function InventoryChanges({model, route, update}) {
  const source = ReportInventoryChanges.index(model);
  const rows = source ? ReportInventoryChanges.select(source, route) : [];
  const pages = Math.ceil(rows.length / 25);
  const page = Math.max(0, Math.min(pages - 1, route.itemPage || 0));
  const shown = usePrintPage(page, 25);
  if (!source) return null;
  const {areas, all, omitted, any} = source;
  const redacted = !!model.data.redacted;
  const change = state => update({itemPage:0, ...state});
  function download() {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob(['\uFEFF', ReportInventoryChanges.csv(rows, areas)], {type:'text/csv;charset=utf-8'}));
    link.download = 'Account-and-Access-Changes.csv';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
  return <section className="card change-list item-changes">
    <h2>Accounts, access and devices</h2>
    {any && <p>{all.length ? 'Added, changed or removed since the baseline, most important first.' : 'Nothing was added, changed or removed in the lists that could be compared.'}
      {redacted && all.length > 0 && ' Names are left out of this copy.'}</p>}
    {all.length > 0 && <>
      <div className="flex change-types" role="group" aria-label="List">
        <button className="btn" aria-pressed={!route.itemArea} onClick={() => change({itemArea:''})}>All {all.length}</button>
        {areas.map(area => [area, all.filter(row => row.area === area.key).length]).filter(([, count]) => count).map(([area, count]) =>
          <button key={area.key} className="btn" aria-pressed={route.itemArea === area.key} onClick={() => change({itemArea:area.key})}>{area.label} {count}</button>)}
      </div>
      <div className="flex">
        <input type="search" aria-label="Search accounts, access and devices" placeholder="Search names, roles and permissions"
          value={route.itemQuery || ''} onChange={e => change({itemQuery:e.target.value})}/>
        <button className="btn" onClick={download} disabled={!rows.length}>Export list CSV</button>
      </div>
      <div className="flex">
        <strong role="status">{rows.length} of {all.length} changes</strong>
        {(route.itemQuery || route.itemArea) && <button className="shell-link" onClick={() => change({itemQuery:'', itemArea:''})}>Clear filters</button>}
      </div>
      {rows.slice(shown.page * shown.size, (shown.page + 1) * shown.size).map((row, i) => {
        const details = [].concat(row.details || []).filter(Boolean);
        return <details className="change-item" key={shown.page + '-' + i}>
          <summary>
            <span className="change-name"><strong>{row.name || row.id || 'Name not available'}</strong>
              <small>{[row.access, row.id !== row.name && row.id].filter(Boolean).join(' · ')}</small></span>
            <span>{row.what}</span>
            <span className="change-label" data-risk={row.risk}>{row.risk}</span>
          </summary>
          <div className="change-detail">
            <small>{areas.find(area => area.key === row.area)?.label} · {row.change}</small>
            {details.length > 0 && <dl className="item-details">{details.map(detail => <div key={detail.field}>
              <dt>{ReportInventoryChanges.field(detail.field)}</dt><dd>{ReportInventoryChanges.describe(row, detail)}</dd></div>)}</dl>}
            {redacted && <p>Details are left out of this copy.</p>}
          </div>
        </details>;
      })}
      <PrintLimit total={rows.length}/>
      {pages > 1 && <div className="flex change-pager">
        <button className="btn" disabled={!page} onClick={() => update({itemPage:page - 1})}>Previous</button>
        {page + 1} of {pages}
        <button className="btn" disabled={page + 1 >= pages} onClick={() => update({itemPage:page + 1})}>Next</button>
      </div>}
      {omitted > 0 && <p role="note">{omitted.toLocaleString()} more changes of low importance are not listed.</p>}
    </>}
    <InventoryChangeNotes areas={areas}/>
  </section>;
}
