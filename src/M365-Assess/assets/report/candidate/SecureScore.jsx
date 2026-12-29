// Microsoft's Secure Score items for places that no check here covers: on-premises Active
// Directory and devices (#1457). They are Microsoft's measurement, so they stay out of the
// findings, the pass rates and the action plan.
const ReportSecureScore = (() => {
  const areas = [
    {id:'Active Directory', icon:'building', from:'Defender for Identity'},
    {id:'Devices', label:'Device', icon:'browser', from:'Defender for Endpoint'},
  ];
  const known = value => typeof value === 'number' && Number.isFinite(value);
  // Floating point noise: 4.999999 of 5 is full.
  const left = item => known(item.maxPoints) && known(item.points) ? Math.max(0, Math.round((item.maxPoints - item.points) * 100) / 100) : null;
  const number = value => known(value) ? String(Math.round(value * 100) / 100) : 'Unknown';
  function read(model) {
    const items = Array.isArray(model.data.secureScoreItems) ? model.data.secureScoreItems.filter(item => item?.title) : [];
    const found = areas.map(area => {
      const own = items.filter(item => item.area === area.id);
      const open = own.filter(item => left(item) !== 0)
        .sort((a, b) => (left(b) ?? -1) - (left(a) ?? -1) || (b.exposedDevices ?? 0) - (a.exposedDevices ?? 0) || a.title.localeCompare(b.title));
      return {...area, items:own, open, full:own.filter(item => left(item) === 0).sort((a, b) => a.title.localeCompare(b.title))};
    }).filter(area => area.items.length);
    return found.length ? found : null;
  }
  // The address comes from Microsoft's data. Only its own admin sites become a link.
  const link = url => /^https:\/\/([a-z0-9-]+\.)+(microsoft|azure|office|office365|microsoftonline)\.(com|us)([/?#]|$)/i.test(url || '') ? url : null;
  return {read, left, number, link};
})();

function SecureScoreTable({title, rows, devices, open}) {
  const {left, number, link} = ReportSecureScore;
  const text = {
    title:item => item.title,
    left:item => number(left(item)),
    points:item => number(item.points) + ' of ' + number(item.maxPoints),
    seen:item => devices ? (item.exposedDevices == null ? '' : item.exposedDevices + ' of ' + item.devices) : item.status,
    userImpact:item => item.userImpact,
  };
  const records = rows.map(item => ({...Object.fromEntries(Object.entries(text).map(([key, value]) => [key, value(item)])), id:item.id, url:link(item.url)}));
  return <TenantInventory title={title} rows={records} open={open}
    columns={{title:'Item', ...(open && {left:'Points to gain'}), points:'Points now', seen:devices ? 'Exposed devices' : 'What Microsoft saw', userImpact:'User impact'}}
    cell={(row, key) => key === 'title' && row.url ? <a href={row.url} target="_blank" rel="noreferrer">{row.title}</a> : undefined}/>;
}

function SecureScorePage({model, navigate}) {
  const areas = ReportSecureScore.read(model);
  return <section className="assess" aria-label="Secure Score">
    <div>
      <h1>Secure Score</h1>
      <p className="assess-note">What Microsoft measures on your devices and in on-premises Active Directory. This assessment did not check these items itself, so they don't count in <b>Findings</b>, the pass rates or the action plan. Items about cloud settings are left out, because <b>Findings</b> covers them.</p>
      <p className="assess-note">0 points can also mean that an item does not apply to you, and Microsoft updates the score up to a day late. Open an item in the Defender portal before you act on it.</p>
      {model.data.score?.length > 0 && <button className="shell-link" onClick={() => navigate('briefing', {brief:'scores'})}>See the total Secure Score <ShellIcon name="forward" size={15}/></button>}
    </div>
    {areas.map(({id, label = id, icon, from, items, open, full}) => <section key={id} aria-label={id}>
      <h2><ShellIcon name={icon} size={20}/> {id}</h2>
      <p className="assess-note">{full.length} of {items.length} items have full points. Source: {from}.</p>
      {open.length > 0 && <SecureScoreTable title={label + ' items with points to gain'} rows={open} devices={id === 'Devices'} open/>}
      {full.length > 0 && <SecureScoreTable title={label + ' items with full points'} rows={full} devices={id === 'Devices'}/>}
    </section>)}
  </section>;
}
reportViews['secure-score'] = SecureScorePage;
