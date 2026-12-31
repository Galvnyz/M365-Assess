// What works today and stops on a known date (#1483). The dates are in
// controls/microsoft-deadlines.json. One check of the run says whether this tenant is
// affected, so an entry never changes a score. Counts go into the text and names only
// into the items, because the client summary may not name anyone.
const ReportComingUp = (() => {
  const lower = value => String(value ?? '').trim().toLowerCase();
  const split = value => String(value ?? '').split(';').map(part => part.trim()).filter(Boolean);
  const plural = (n, one, many = one + 's') => n.toLocaleString('en') + ' ' + (n === 1 ? one : many);
  const day = value => new Date(value + 'T00:00:00Z').toLocaleDateString('en', {year:'numeric', month:'short', day:'numeric', timeZone:'UTC'});
  const read = (model, file) => ReportInventory.records(model, ReportInventory.source(model, file)).rows || null;

  // The apps on the allow list, or without one the apps that hold a permission for EWS.
  // A last sign-in can be for another service, so it never proves that an app uses EWS.
  function ews(model, {State:state, AllowedAppIds:listed}) {
    const rows = read(model, '06b-Enterprise-Apps.csv');
    const every = r => split(r.ApplicationPermissions).some(name => /^full_access_as_app\b/i.test(name));
    const signedIn = r => [...split(r.DelegatedPermissions), ...split(r.UserConsentPermissions)].some(name => /^EWS\.AccessAsUser\.All$/i.test(name));
    const ids = [].concat(listed || []).map(lower).filter(Boolean);
    const found = state === 'Listed' ? ids.map(id => rows?.find(r => lower(r.AppId) === id) || {AppId:id})
      : (rows || []).filter(r => every(r) || signedIn(r));
    const items = found.map(r => [r.DisplayName || r.AppId, r.PublisherName || r.VerifiedPublisher || r.Origin || 'Not in the list of apps',
      [every(r) ? 'Every mailbox' : signedIn(r) ? 'Mailboxes of people who sign in' : 'No permission found', /^false$/i.test(r.Enabled) && 'turned off'].filter(Boolean).join(', '),
      r.LastSignInDateTime ? ReportInventory.date(r.LastSignInDateTime) : /^available$/i.test(r.SignInDataStatus) ? 'None recorded' : 'Not collected']);
    const n = items.length, unnamed = rows ? '' : ' This report does not hold the list of apps, so they are not named.';
    const text = state === 'Listed' ? plural(n, 'app') + ' on the allow list ' + (n === 1 ? 'stops' : 'stop') + ' getting mail and calendars this way.' + unnamed
      : state === 'NoList' ? 'EWS is on, but no app is on the allow list, so Microsoft already blocks every app.' + (n ? ' ' + plural(n, 'app has', 'apps have') + ' permission and can no longer get in.' : unnamed)
      : n ? plural(n, 'app has', 'apps have') + ' permission to use EWS, and it is on.'
      : 'EWS is on.' + (unnamed || ' No app with permission for it was found, but an older Outlook for Mac or an Excel query can still use it.');
    const ordinals = found.map(r => r.$ordinal).filter(Boolean);
    return {text, items, headers:['App', 'Publisher', 'Can reach', 'Last sign-in, any service'],
      inventory:ordinals.length ? {tab:'enterprise-apps', focus:{ordinals, title:'Apps that can use Exchange Web Services', from:'From Coming up'}} : null};
  }

  // Who may send with only a password comes from Exchange, who did from the sign-in log.
  // Only a log that was read to the end can say "nobody".
  function smtp(model, {Allowed:allowed, TurnedOn:turnedOn, OrganizationAllows:everyone}) {
    const log = read(model, '03b-SMTP-Sign-Ins.csv') || [];
    const coverage = log.find(r => lower(r.RowType) === 'coverage'), status = lower(coverage?.DataStatus);
    const days = coverage?.PeriodDays || '30', used = log.filter(r => lower(r.RowType) === 'account');
    const own = [].concat(turnedOn || []).filter(Boolean), on = new Set(own.map(box => lower(box.Address)));
    const seen = new Set(used.map(r => lower(r.UserPrincipalName)));
    const items = [
      ...used.map(r => [r.UserPrincipalName, on.has(lower(r.UserPrincipalName)) ? 'This mailbox' : everyone ? 'The organization' : 'Not recorded',
        ReportInventory.date(r.LastSignIn) + ', ' + plural(Number(r.SignIns) || 0, 'sign-in'), split(r.IPAddresses).join(', ')]),
      ...own.filter(box => !seen.has(lower(box.Address))).map(box => [box.Address || box.Name, 'This mailbox', status === 'read' ? 'None in ' + days + ' days' : 'Not known', '']),
    ];
    const may = plural(Number(allowed) || 0, 'mailbox', 'mailboxes') + ' may send this way.';
    const who = plural(used.length, 'account') + ' signed in with only a password to send mail in the last ' + days + ' days.';
    const text = used.length ? (status === 'read' ? '' : 'At least ') + who
      : status === 'read' ? may + ' Nobody did in the last ' + days + ' days.'
      : may + ' ' + (status === 'incomplete' ? 'The sign-in log was not read to the end, so it is not known who does.'
        : status === 'not licensed' ? 'It is not known who does, because the sign-in log needs Microsoft Entra ID P1.'
        : 'The sign-in log was not read, so it is not known who does.');
    return {text, items, headers:['Account', 'Allowed by', 'Last use', 'Sent from']};
  }
  const details = {'EXO-EWS-001':ews, 'EXO-SMTPAUTH-001':smtp};

  const shows = row => ['Fail', 'Warning', 'Review', 'Unknown', 'Skipped'].includes(row.status);
  const when = (item, now) => {
    const past = Date.parse(item.date + 'T00:00:00Z') <= now;
    return {past, when:past ? 'Since ' + item.when.charAt(0).toLowerCase() + item.when.slice(1) : item.when};
  };

  // Soonest first. A check that passed or did not run has nothing to say here.
  function project(model, now = Date.now()) {
    return microsoftDeadlines.deadlines.flatMap(item => {
      const row = model.findings.find(r => ptBaseId(r.checkId) === item.checkId);
      if (!row || row.hidden || !shows(row)) return [];
      const unread = ['Unknown', 'Skipped'].includes(row.status);
      const raw = !unread && ReportEvidence.details(row).raw;
      const found = unread ? {text:'This run could not read whether this tenant is affected.'}
        : raw && typeof raw === 'object' && details[item.checkId] ? details[item.checkId](model, raw)
        : {text:model.data.redacted ? 'This tenant is affected. The details are left out of this copy.' : ReportEvidence.text(row.current)};
      return [{...item, ...when(item, now), items:[], headers:[], ...found, row, unread, checkedDay:day(item.checked)}];
    }).sort((a, b) => a.date.localeCompare(b.date));
  }
  // One line for the finding itself, so that the date is not only on the Briefing.
  function note(row, now = Date.now()) {
    const item = shows(row) && microsoftDeadlines.deadlines.find(entry => entry.checkId === ptBaseId(row.checkId));
    return item ? when(item, now).when + ': ' + item.stops : '';
  }
  return {project, note};
})();

function ComingUp({entries, navigate, openFinding}) {
  if (!entries.length) return null;
  return <section className="coming-up" aria-labelledby="coming-up">
    <h2 id="coming-up">Coming up</h2>
    <p className="muted">Microsoft switches these off. What uses them stops working, even if nothing is wrong today. The dates do not change a score.</p>
    <div className="coming-list">{entries.map(entry => <details key={entry.id}>
      <summary>
        <span className={'coming-when' + (entry.past ? ' past' : '')}>{entry.when}</span>
        <span><strong>{entry.title}</strong><small>{entry.text}</small></span>
        <ShellIcon name="down" size={16}/>
      </summary>
      <div className="coming-more">
        <p>{entry.stops}</p>
        <p><strong>What to do:</strong> {entry.action}</p>
        {entry.items.length > 0 && <TableWrap className="assess-table" role="region" tabIndex={0} aria-label={'Affected by: ' + entry.title}><table>
          <thead><tr>{entry.headers.map(label => <th key={label} scope="col">{label}</th>)}</tr></thead>
          <tbody>{entry.items.map((cells, i) => <tr key={i}>
            <th scope="row">{cells[0]}</th>{cells.slice(1).map((cell, j) => <td key={j}>{cell || <span className="muted">—</span>}</td>)}
          </tr>)}</tbody>
        </table></TableWrap>}
        <div className="flex">
          <button className="shell-link" onClick={() => openFinding(entry.row.instanceId, 'finding')}>View the check<span className="sr">: {entry.title}</span></button>
          {entry.inventory && <button className="shell-link" onClick={() => navigate('inventory', entry.inventory)}>Show these apps in Inventory</button>}
          <a className="shell-link" href={entry.source.url} target="_blank" rel="noreferrer">{entry.source.title} ↗</a>
          <small className="muted">Date checked {entry.checkedDay}</small>
        </div>
      </div>
    </details>)}</div>
  </section>;
}
