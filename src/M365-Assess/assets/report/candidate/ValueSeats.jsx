// What the licenses cost attention for: seats that nobody uses, dates that come up and
// services with few active users (#1396 to #1398). Counts only. The accounts are in Inventory.
const ReportSeats = (() => {
  const list = value => Array.isArray(value) ? value.filter(item => item && typeof item === 'object') : [];
  const amount = value => Number.isFinite(value) ? value : 0;
  const day = value => /^\d{4}-\d\d-\d\d$/.test(value || '') ?
    new Date(value + 'T00:00:00Z').toLocaleDateString('en', {year:'numeric', month:'short', day:'numeric', timeZone:'UTC'}) : '';
  // An account can have more than one reason, so the reasons are not added up to a total.
  const review = product => amount(product.unassigned) + amount(product.disabled?.length) + amount(product.inactive?.length) +
    list(product.included).reduce((sum, item) => sum + amount(item.accounts?.length), 0);
  function read(model) {
    const value = model.data.valueOpportunity || {}, seats = value.seats;
    const products = list(seats?.products).sort((a, b) => review(b) - review(a) || a.name.localeCompare(b.name));
    const usage = list(value.usage);
    return {
      seats: seats && (products.length || seats.leftOut?.length) ? {...seats, products, leftOut:seats.leftOut || []} : null,
      subscriptions: list(value.subscriptions),
      usage: usage.length ? {rows:usage.filter(row => row.status === 'Read'), refused:usage.find(row => row.status !== 'Read')?.status} : null,
    };
  }
  // Graph gives the date of the next state and not whether the subscription renews by itself.
  // In the grace period it can still be the date on which the subscription expired.
  function next({status, trial, days}) {
    const past = Number.isFinite(days) && days < 0;
    if (status === 'Warning') return (trial ? 'Trial is over' : 'Expired') + (past ? ', still works for now' : ', stops working');
    if (status === 'Suspended') return past ? 'Stopped working' : 'Stopped working, data is deleted';
    if (status === 'LockedOut') return 'Locked by Microsoft';
    return trial ? 'Trial ends' : 'Renews or ends';
  }
  const away = days => !Number.isFinite(days) ? '' : days === 0 ? 'today' : days < 0 ? -days + (days === -1 ? ' day ago' : ' days ago') : 'in ' + days + (days === 1 ? ' day' : ' days');
  return {read, review, next, away, day};
})();

// A number that opens its accounts in Inventory, or only the number when the report does not hold them.
function SeatAccounts({accounts, title, model, navigate}) {
  const count = accounts?.length || 0;
  if (!count) return <span className="muted">0</span>;
  if (!reportSections(model).inventory.some(({set}) => set.id === 'users')) return count.toLocaleString();
  return <button className="shell-link" onClick={() => navigate('inventory', {tab:'users', focus:{ordinals:accounts, title, from:'From Value Opportunity'}})}>
    {count.toLocaleString()}<span className="sr"> accounts: {title}</span></button>;
}

function ValueSeats({seats, model, navigate}) {
  const {products, leftOut, accountsRead, signInRead, inactiveDays} = seats;
  const account = {model, navigate};
  return <section aria-labelledby="value-seats">
    <h2 id="value-seats">Seats to review</h2>
    <p className="assess-note">Paid seats that may not be needed. Look at each one before you remove it: a shared mailbox, a service account or someone on leave can need its license.
      An account can count in more than one column.
      {accountsRead && signInRead && /^https:\/\/learn\.microsoft\.com\//.test(seats.learnUrl) && <> Microsoft suggests a limit of 90 to 180 days for <a className="shell-link" href={seats.learnUrl} target="_blank" rel="noreferrer">inactive accounts</a>.</>}</p>
    {!accountsRead && <p className="shell-warning" role="note">This run did not collect the accounts, so only seats that are not assigned are shown. A run with -Comprehensive collects them.</p>}
    {accountsRead && !signInRead && <p className="shell-warning" role="note">Inactive accounts were not checked, because the sign-in dates could not be read. They need Microsoft Entra ID P1 and the AuditLog.Read.All permission.</p>}
    {products.length > 0 ? <TableWrap className="assess-table seat-table" role="region" tabIndex={0} aria-label="Seats to review"><table>
      <thead><tr>
        <th scope="col">Product</th><th scope="col">Seats</th><th scope="col">Not assigned</th>
        {accountsRead && <><th scope="col">On disabled accounts</th>
          <th scope="col">No sign-in for {inactiveDays} days</th>
          <th scope="col">Included in another product of the account</th></>}
      </tr></thead>
      <tbody>{products.map(product => <tr key={product.name}>
        <th scope="row">{product.name}</th>
        <td>{product.seats.toLocaleString()}</td>
        <td>{product.unassigned ? product.unassigned.toLocaleString() : <span className="muted">0</span>}
          {product.assigned > product.seats && <div className="muted">{(product.assigned - product.seats).toLocaleString()} more assigned than seats</div>}</td>
        {accountsRead && <>
          <td><SeatAccounts accounts={product.disabled} title={'Disabled accounts with ' + product.name} {...account}/></td>
          <td>{signInRead ? <SeatAccounts accounts={product.inactive} title={'No sign-in for ' + inactiveDays + ' days, with ' + product.name} {...account}/> : <span className="muted">Not checked</span>}</td>
          <td>{product.included?.length ? product.included.map(item => <div key={item.by}>
            <SeatAccounts accounts={item.accounts} title={product.name + ' next to ' + item.by} {...account}/> also {item.accounts.length === 1 ? 'has' : 'have'} {item.by}</div>) : <span className="muted">0</span>}</td>
        </>}
      </tr>)}</tbody>
    </table></TableWrap> : <p>There are no paid seats in this tenant.</p>}
    {leftOut.length > 0 && <p className="assess-note">Free, trial and self-service products and tenant capacity are left out: {leftOut.join(', ')}.</p>}
    {seats.suspended?.length > 0 && <p className="assess-note">Assigned, but every seat is suspended, so the license gives nothing: {seats.suspended.join(', ')}.</p>}
  </section>;
}

function ValueSubscriptions({subscriptions}) {
  return <section aria-labelledby="value-dates">
    <h2 id="value-dates">Renewal and end dates</h2>
    <p className="assess-note">Microsoft gives the date on which each subscription moves on unless it is renewed. It does not say which ones renew by themselves.</p>
    <TableWrap className="assess-table" role="region" tabIndex={0} aria-label="Renewal and end dates"><table>
      <thead><tr>{['Product', 'Seats', 'What happens', 'Date'].map(label => <th key={label} scope="col">{label}</th>)}</tr></thead>
      <tbody>{subscriptions.map((item, i) => <tr key={i}>
        <th scope="row">{item.name}{item.trial && <> <span className="value-trial">Trial</span></>}</th>
        <td>{item.seats.toLocaleString()}</td>
        <td>{ReportSeats.next(item)}</td>
        <td>{ReportSeats.day(item.date) ? <>{ReportSeats.day(item.date)} <span className="muted">({ReportSeats.away(item.days)})</span></> : <span className="muted">No date given</span>}</td>
      </tr>)}</tbody>
    </table></TableWrap>
  </section>;
}

function ValueUsage({usage}) {
  const {rows, refused} = usage;
  const periods = [...new Set(rows.map(row => row.area))].map(area => {
    const row = rows.find(item => item.area === area);
    return area + ': ' + row.periodDays + ' days until ' + ReportSeats.day(row.refreshDate);
  });
  return <section aria-labelledby="value-usage">
    <h2 id="value-usage">Active users</h2>
    {refused && !rows.length ? <p>{refused}. Microsoft offers these counts in the global cloud only.</p> : <>
      <p className="assess-note">How many people used each service. The number of users is Microsoft's own count and can differ from the licenses in this tenant. {periods.join('. ')}.</p>
      <TableWrap className="assess-table" role="region" tabIndex={0} aria-label="Active users"><table>
        <thead><tr>{['Service', 'Users', 'Active users', 'Share'].map(label => <th key={label} scope="col">{label}</th>)}</tr></thead>
        {[...new Set(rows.map(row => row.area))].map(area => <tbody key={area}>
          <tr className="value-area"><th scope="rowgroup" colSpan={4}>{area}</th></tr>
          {rows.filter(row => row.area === area).map(row => <tr key={row.service}>
            <th scope="row">{row.service}</th>
            <td>{row.users.toLocaleString()}</td>
            <td>{row.active.toLocaleString()}</td>
            <td>{row.users ? Math.round(row.active / row.users * 100) + '%' : <span className="muted">—</span>}</td>
          </tr>)}
        </tbody>)}
      </table></TableWrap>
    </>}
  </section>;
}
