function PostureTileBar({ t }) {
  const seg = (n, cls) => n > 0 ? <span key={cls} className={cls} style={{ flex: n }}/> : null;
  return (
    <div className="pt-bar" aria-hidden="true">
      {seg(t.counts.pass, 'pass')}{seg(t.counts.warn, 'warn')}{seg(t.counts.fail, 'fail')}
      {seg(t.counts.person, 'person')}{seg(t.counts.unmeasured, 'unmeasured')}
    </div>
  );
}

function PostureTile({ t, onSelect }) {
  const measured = t.state !== 'missing' && t.state !== 'na';
  const notes = [];
  if (measured && t.counts.unmeasured > 0) notes.push(`${t.counts.unmeasured} not measured`);
  if (measured && t.counts.person > 0) notes.push(`${t.counts.person} need${t.counts.person === 1 ? 's' : ''} a person`);
  if (measured && t.missingSections.length) notes.push(`${t.missingSections.join(' and ')} not run`);
  if (t.incomplete.length) notes.push(`partial collection: ${t.incomplete.join('; ')}`);
  const clickable = t.total > 0 && typeof onSelect === 'function';
  const body = (
    <>
      <div className="pt-head">
        <span className="pt-name">{t.label}</span>
        <span className="pt-verdict">{t.verdict}</span>
      </div>
      {measured
        ? <div className="pt-count"><b>{t.counts.pass}</b> of {t.scored} scored check{t.scored === 1 ? '' : 's'} pass</div>
        : <div className="pt-count pt-muted">{t.reason}</div>}
      {measured && <PostureTileBar t={t}/>}
      {t.metric
        ? <div className={'pt-metric' + (t.metric.bad ? ' bad' : '')}><b>{t.metric.value}</b> {t.metric.unit}</div>
        : (measured && t.hasMetric && <div className="pt-metric pt-muted">Supporting data not collected</div>)}
      {t.gaps.length > 0 && (
        <div className="pt-weakest">
          <span className="pt-label">Weakest</span>{t.gaps[0].setting}
          {t.gaps.length > 1 && <span className="pt-muted"> +{t.gaps.length - 1} more</span>}
        </div>
      )}
      <div className="pt-foot">
        {t.total ? `From ${t.total} check${t.total === 1 ? '' : 's'}` : 'No checks'}
        {notes.length > 0 && ' · ' + notes.join(' · ')}
      </div>
    </>
  );
  if (!clickable) return <div className={'pt-tile ' + t.state}>{body}</div>;
  return (
    <button type="button" className={'pt-tile ' + t.state} onClick={() => onSelect(t.id)}
      title={`Show the ${t.total} finding${t.total === 1 ? '' : 's'} behind ${t.label}`}>
      {body}
    </button>
  );
}

function PostureTiles({ onAreaSelect }) {
  const row = ptDeriveRow(D);
  if (row.collapsed) {
    return (
      <div className="pt-collapsed">
        No configuration areas were collected in this run, so there is nothing to summarise here.
        {row.huntRan && ' The compromise hunt result is in the briefing summary above.'}
        {' '}Run the standard sections to see posture by area.
      </div>
    );
  }
  return (
    <div className="pt-grid">
      {row.tiles.map(t => <PostureTile key={t.id} t={t} onSelect={onAreaSelect}/>)}
    </div>
  );
}
