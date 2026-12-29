// Whether the features in the tenant's licenses are in use (#1395). How well a feature is
// configured is a separate question, and Findings answers it.
const ReportValue = (() => {
  const results = [
    {id:'In use', icon:'checkCircle', tone:'good'},
    {id:'Partly set up', icon:'partial', tone:'warn'},
    {id:'Not in use', icon:'ban', tone:'review'},
    {id:'Not verified', icon:'verify', tone:'muted'},
  ];
  const efforts = {'Quick Win':'Low effort', Medium:'Medium effort', Strategic:'Larger project'};
  const list = value => Array.isArray(value) ? value.filter(item => item && typeof item === 'object') : [];
  const rank = feature => Object.keys(efforts).indexOf(feature.effort) + (feature.needsFirst?.length ? .5 : 0);
  function read(model) {
    const value = model.data.valueOpportunity;
    const features = list(value?.features), notLicensed = list(value?.notLicensed);
    if (!features.length && !notLicensed.length) return null;
    return {licensesRead:value.licensesRead !== false, features, notLicensed,
      counts:results.map(result => ({...result, count:features.filter(f => f.result === result.id).length})),
      // Lowest effort first. A feature that waits for another one follows those that don't.
      start:features.filter(f => f.result === 'Not in use').sort((a, b) => rank(a) - rank(b))};
  }
  return {read, results, efforts, startCount:6};
})();

function ValueResult({result}) {
  const {icon, tone} = ReportValue.results.find(item => item.id === result) || ReportValue.results[3];
  return <span className="value-result" data-tone={tone}><ShellIcon name={icon} size={16}/>{result}</span>;
}

// The checks or the collected file that decided the result.
function ValueEvidence({feature, model, navigate, openFinding}) {
  const ids = model.findings.filter(row => feature.checks?.includes(ptBaseId(row.checkId))).map(row => row.instanceId);
  const src = feature.source && ReportAssessment.sources(model).find(item => item.fileName === feature.source && item.state !== 'Blocked');
  return <>
    {src && <button className="shell-link" onClick={() => navigate('assessment', {tab:'sources', sourceId:src.sourceId})}>
      View source<span className="sr"> for {feature.name}</span></button>}
    {ids.length > 0 && <button className="shell-link" onClick={() => openFinding(ids[0], 'finding', ids)}>
      {ids.length === 1 ? 'Open check' : 'Open ' + ids.length + ' checks'}<span className="sr"> for {feature.name}</span></button>}
  </>;
}
const ValueLearn = ({feature}) => /^https:\/\/learn\.microsoft\.com\//.test(feature.learnUrl) &&
  <a className="shell-link" href={feature.learnUrl} target="_blank" rel="noreferrer">Microsoft Learn<span className="sr"> about {feature.name}</span></a>;

function ValueOpportunityPage(props) {
  const {model} = props;
  const {licensesRead, features, notLicensed, counts, start} = ReportValue.read(model);
  const {seats, subscriptions, usage} = ReportSeats.read(model);
  const unverified = counts[3].count;
  const verified = features.length - unverified;
  const allTitle = licensesRead ? 'All licensed features' : 'All features';
  return <section className="assess value" aria-label="Value Opportunity">
    <div>
      <h1>Value Opportunity</h1>
      <p className="assess-note">Which security and compliance features in your licenses are in use. How well a feature is configured is on Findings.</p>
    </div>
    {!licensesRead && <p className="shell-warning" role="note">The licenses could not be read. This list can include features that you don't own, and a feature that is not in use shows as Not verified.</p>}
    <section className="card" aria-label="Licensed features by result">
      <dl className="value-counts">{counts.map(({id, tone, count}) => <div key={id} data-tone={tone}><dt>{id}</dt><dd>{count}</dd></div>)}</dl>
      <p className="assess-note">{features.length} {features.length === 1 ? 'feature' : 'features'} {licensesRead ? 'in your licenses' : 'checked'}.
        {licensesRead && unverified > verified && ' Most could not be verified, because this run did not collect the data that shows it. A run with -Comprehensive collects it.'}</p>
    </section>
    <section aria-labelledby="value-start">
      <h2 id="value-start">Start here</h2>
      {start.length ? <>
        <p className="assess-note">Your licenses include these, and they are not in use. The ones that take the least effort come first.
          {start.length > ReportValue.startCount && ' These are ' + ReportValue.startCount + ' of ' + start.length + '. The others are in the table below.'}</p>
        <ol className="value-start">{start.slice(0, ReportValue.startCount).map(feature => <li className="card" key={feature.id}>
          <div className="value-title"><h3>{feature.name}</h3><span>{ReportValue.efforts[feature.effort]}</span></div>
          <p>{feature.description}</p>
          <dl>
            <div><dt>What was found</dt><dd>{feature.evidence}</dd></div>
            {feature.products?.length > 0 && <div><dt>Included in</dt><dd>{feature.products.join(', ')}</dd></div>}
            {feature.needsFirst?.length > 0 && <div><dt>Set up first</dt><dd>{feature.needsFirst.join(', ')}</dd></div>}
          </dl>
          <div className="value-links"><ValueEvidence {...props} feature={feature}/><ValueLearn feature={feature}/></div>
        </li>)}</ol>
      </> : <p>{!licensesRead ? 'This list needs the licenses, which could not be read.' : verified ? 'Every licensed feature that could be verified is in use or partly set up.' : 'No licensed feature could be verified in this run.'}</p>}
    </section>
    {seats && <ValueSeats {...props} seats={seats}/>}
    {subscriptions.length > 0 && <ValueSubscriptions subscriptions={subscriptions}/>}
    {usage && <ValueUsage usage={usage}/>}
    {features.length > 0 && <section>
      <h2 id="value-all">{allTitle}</h2>
      <TableWrap className="assess-table value-table" role="region" tabIndex={0} aria-label={allTitle}><table>
        <thead><tr>{['Feature', 'Result', 'What was found', 'Included in', 'Effort'].map(label => <th key={label} scope="col">{label}</th>)}</tr></thead>
        {[...new Set(features.map(f => f.category))].map(category => <tbody key={category}>
          <tr className="value-area"><th scope="rowgroup" colSpan={5}>{category}</th></tr>
          {features.filter(f => f.category === category).map(feature => <tr key={feature.id}>
            <th scope="row">{feature.name}</th>
            <td><ValueResult result={feature.result}/></td>
            <td>{feature.evidence}<div className="value-links"><ValueEvidence {...props} feature={feature}/></div></td>
            <td>{feature.products?.join(', ') || <span className="muted">—</span>}
              {feature.trial && <div className="value-trial-note">Trial only: {ReportSeats.day(feature.trial.date) ? 'ends on ' + ReportSeats.day(feature.trial.date) : 'no end date given'}</div>}</td>
            <td>{ReportValue.efforts[feature.effort]?.replace(' effort', '') || <span className="muted">—</span>}</td>
          </tr>)}
        </tbody>)}
      </table></TableWrap>
    </section>}
    {notLicensed.length > 0 && <details className="card value-more">
      <summary>Needs another license ({notLicensed.length})</summary>
      <p className="assess-note">These features are not in your licenses. The list is for reference and is not a recommendation to buy.</p>
      <dl>{notLicensed.map(feature => <div key={feature.id}>
        <dt>{feature.name}</dt>
        <dd>{feature.description} <span className="muted">Included in {feature.licenseName}.</span> <ValueLearn feature={feature}/></dd>
      </div>)}</dl>
    </details>}
  </section>;
}
reportViews['value-opportunity'] = ValueOpportunityPage;
