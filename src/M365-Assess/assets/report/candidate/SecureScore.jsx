// Microsoft's Secure Score items for places that no check here covers: on-premises Active
// Directory and devices (#1457). They are Microsoft's measurement, so they stay out of the
// findings, the pass rates and the action plan. For the settings that both measure, the
// finding shows Microsoft's answer next to ours (#1458). It never changes a result.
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
  const answer = row => row.microsoft?.title ? row.microsoft : null;
  const differences = model => model.findings.filter(row => answer(row)?.agreement === 'differs');
  // 'Mailbox auditing is on · 3 of 3 points'. Microsoft's own words can be missing.
  const said = ({status, points, maxPoints, answer}) => [status,
    answer === 'unknown' ? 'no points, because Microsoft did not measure it' : number(points) + ' of ' + number(maxPoints) + ' points'].filter(Boolean).join(' · ');
  // Worth telling when Microsoft's answer adds something: it differs, or the check needs a person.
  function note(row) {
    const found = answer(row);
    if (!found) return null;
    const {agreement, title, reason} = found, known = agreement === 'known' && reason;
    if (agreement !== 'differs' && !known && row.status !== 'Review') return null;
    return {title, said:said(found), url:link(found.url),
      heading:agreement === 'differs' ? 'Microsoft gives a different answer' : known ? 'Why Microsoft gives a different answer' : 'What Microsoft says',
      text:(known ? reason : agreement === 'differs' ? 'One of the two is wrong or measures something else. Check the setting before you act.'
        : 'Use it as a hint. It does not decide this check.') + ' Microsoft can be days behind after a change.'};
  }
  return {read, left, number, link, answer, differences, said, note};
})();

function MicrosoftAnswer({row}) {
  const note = ReportSecureScore.note(row);
  if (!note) return null;
  const {heading, title, said, text, url} = note;
  return <section className="ex-note"><h3>{heading}</h3>
    <p><strong>{title}</strong><br/>{said}</p>
    <p>{text}</p>
    {url && <p><a href={url} target="_blank" rel="noreferrer">Open the Secure Score item ↗</a></p>}
  </section>;
}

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

function SecureScoreDifferences({rows, openFinding}) {
  if (!rows.length) return null;
  const ids = rows.map(row => row.instanceId);
  const records = rows.map(row => ({id:row.instanceId, setting:row.setting || row.checkId, ours:ReportModel.resultLabel(row),
    microsoft:ReportSecureScore.said(row.microsoft), item:row.microsoft.title}));
  return <section aria-label="Different answers">
    <h2><ShellIcon name="choice" size={20}/> Different answers</h2>
    <p className="assess-note">For these settings, Secure Score and this assessment disagree. One of the two is wrong or measures something else, so check the setting before you act. Microsoft can be days behind after a change.</p>
    <TenantInventory title="Settings with different answers" rows={records} open columns={{setting:'Finding', ours:'This assessment', microsoft:'Microsoft', item:'Secure Score item'}}
      cell={(row, key) => key === 'setting' ? <button className="shell-link" onClick={() => openFinding(row.id, 'finding', ids)}>{row.setting}</button> : undefined}/>
  </section>;
}

function SecureScorePage({model, navigate, openFinding}) {
  const areas = ReportSecureScore.read(model) || [], differences = ReportSecureScore.differences(model);
  return <section className="assess" aria-label="Secure Score">
    <div>
      <h1>Secure Score</h1>
      <p className="assess-note">What Microsoft measures on your devices and in on-premises Active Directory. This assessment did not check these items itself, so they don't count in <b>Findings</b>, the pass rates or the action plan. <b>Findings</b> covers the cloud settings and shows Microsoft's answer in the evidence. Here you only see the ones where the two disagree.</p>
      <p className="assess-note">0 points can also mean that an item does not apply to you, and Microsoft updates the score up to a day late. Open an item in the Defender portal before you act on it.</p>
      {model.data.score?.length > 0 && <button className="shell-link" onClick={() => navigate('briefing', {brief:'scores'})}>See the total Secure Score <ShellIcon name="forward" size={15}/></button>}
    </div>
    <SecureScoreDifferences rows={differences} openFinding={openFinding}/>
    {areas.map(({id, label = id, icon, from, items, open, full}) => <section key={id} aria-label={id}>
      <h2><ShellIcon name={icon} size={20}/> {id}</h2>
      <p className="assess-note">{full.length} of {items.length} {items.length === 1 ? 'item has' : 'items have'} full points. Source: {from}.</p>
      {open.length > 0 && <SecureScoreTable title={label + ' items with points to gain'} rows={open} devices={id === 'Devices'} open/>}
      {full.length > 0 && <SecureScoreTable title={label + ' items with full points'} rows={full} devices={id === 'Devices'}/>}
    </section>)}
  </section>;
}
reportViews['secure-score'] = SecureScorePage;
