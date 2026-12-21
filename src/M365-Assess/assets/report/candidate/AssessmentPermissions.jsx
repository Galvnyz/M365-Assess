// Assessment details · Permissions. Reads _PermissionDeficits.json: Graph
// permissions, the app's Entra read roles (app-only), service sign-ins and
// tenant-side requirements the tool cannot verify. Older files carry only the
// Graph keys; the extra groups are then left out.
const AccessLabels = {
  service: {Graph:'Microsoft Graph', ExchangeOnline:'Exchange Online', Purview:'Purview (Security & Compliance)', Teams:'Microsoft Teams'},
  signIn: {Connected:'Signed in', Failed:'Sign-in failed', NotInstalled:'Module not installed', NotLicensed:'Not licensed', NotAttempted:'Not attempted'},
  role: assigned => assigned === true ? 'Assigned' : assigned === false ? 'Missing' : 'Not verified',
};

function AccessGroup({title, rows}) {
  if (!rows.length) return null;
  return <>
    <h3 className="assess-access-group">{title}</h3>
    {rows.map(([key, name, state]) => <div className="assess-line" key={key}><span>{name}</span><span>{state}</span></div>)}
  </>;
}

function AssessmentPermissions({model}) {
  const p = model.data.permissions;
  if (!p) return <p className="card">No permissions file was supplied. Access could not be verified.</p>;
  const values = k => ReportAssessment.list(k);
  const summary = k => k == null ? 'Unknown' : values(k).length;
  const missing = values(p.missing);
  const sections = [...new Set([...values(p.activeSections),...Object.keys(p.sections || {})])];
  const granted = values(p.granted).map(v => v.toLowerCase());
  const directory = p.directoryRoles;
  const roles = values(directory?.roles);
  const rolesMissing = roles.filter(r => r.assigned === false).map(r => r.name);
  const services = values(p.services);
  const serviceName = name => AccessLabels.service[name] || name;
  const failed = services.filter(s => s.status === 'Failed').map(s => serviceName(s.name));
  const rolesText = !directory ? null
    : roles.length ? roles.map(r => r.name + ' · ' + AccessLabels.role(r.assigned).toLowerCase()).join(', ')
    : directory.note || (directory.checked ? 'None required by the selected sections' : 'Not checked');
  const signInText = services.length ? services.map(s => serviceName(s.name) + ' · ' +
    (AccessLabels.signIn[s.status] || s.status).toLowerCase()).join(', ') : null;
  return <>
    <div className="card">
      <h2>Access at collection time</h2>
      <AssessmentFields values={{authentication:p.authMode, recorded:p.generatedAtUtc, version:p.assessmentVersion,
        activeSections:values(p.activeSections).join(', '), required:summary(p.required), granted:summary(p.granted),
        missing:summary(p.missing), roles:rolesText, signIns:signInText}}
        labels={{required:'Graph permissions required', granted:'Graph permissions granted', missing:'Graph permissions missing',
          roles:'Entra roles', signIns:'Service sign-ins'}}/>
      {missing.length > 0 && <p className="shell-warning">Missing Graph permissions · {missing.join(', ')}</p>}
      {rolesMissing.length > 0 && <p className="shell-warning">Missing Entra roles · {rolesMissing.join(', ')}</p>}
      {failed.length > 0 && <p className="shell-warning">Sign-in failed · {failed.join(', ')}</p>}
      {directory?.checked && roles.length > 0 && directory.note && <p className="muted">{directory.note}</p>}
      <p className="muted">Collector failures and permission deficits are recorded separately. A granted permission alone does not prove a collector succeeded.</p>
    </div>
    <h2>Access by section</h2>
    <div className="card assess-list">
      {sections.map(section => {
        const scope = p.sections?.[section];
        const gap = values(scope?.missing);
        const required = values(scope?.required);
        const sectionRoles = roles.filter(r => values(r.sections).includes(section));
        const roleGap = values(scope?.roles?.missing);
        const sectionServices = values(scope?.services);
        const prerequisites = values(scope?.prerequisites);
        const deficit = gap.length || roleGap.length || sectionServices.some(s => s.status === 'Failed') || scope?.ok === false;
        const state = deficit ? 'Deficit' : scope?.ok === true ? 'No reported deficit' : 'Unknown';
        return <details key={section}><summary><span>{section}</span><span>{state}</span></summary>
          <p>{scope?.required == null ? 'Unknown Graph permissions' : ReportAssessment.count(required.length, 'Graph permission')} required
            · {summary(scope?.missing)} missing
            {sectionRoles.length > 0 && <> · {ReportAssessment.count(sectionRoles.length, 'Entra role')} required · {roleGap.length} missing</>}</p>
          <AccessGroup title="Graph permissions" rows={[...new Set([...required,...gap])].map(name =>
            [name, <code>{name}</code>, gap.includes(name) ? 'Missing' : granted.includes(name.toLowerCase()) ? 'Granted' : 'Unconfirmed'])}/>
          <AccessGroup title="Entra roles" rows={sectionRoles.map(r =>
            [r.name, r.name, roleGap.includes(r.name) ? 'Missing' : AccessLabels.role(r.assigned)])}/>
          <AccessGroup title="Service sign-ins" rows={sectionServices.map(s =>
            [s.name, serviceName(s.name), AccessLabels.signIn[s.status] || s.status])}/>
          <AccessGroup title="Other requirements" rows={prerequisites.map(text => [text, text, 'Not verified by the tool'])}/>
        </details>;
      })}
      {!sections.length && <p>No section details were recorded.</p>}
      {['required','granted','missing'].map(k => p[k] != null && <details key={k}>
        <summary>All {k} Graph permissions ({summary(p[k])})</summary>
        {values(p[k]).map(name => <p key={name}><code>{name}</code></p>)}
      </details>)}
    </div>
  </>;
}
