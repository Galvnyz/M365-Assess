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
  const unknown = values(p.unverified);
  const grants = values(p.servicePermissions);
  const grantName = g => g.resource + ' / ' + g.permission;
  const sections = [...new Set([...values(p.activeSections),...Object.keys(p.sections || {})])];
  const granted = values(p.granted).map(v => v.toLowerCase());
  const directory = p.directoryRoles;
  const roles = values(directory?.roles);
  const rolesUnknown = roles.filter(r => r.assigned == null).map(r => r.name);
  const rolesMissing = roles.filter(r => r.assigned === false).map(r => r.name);
  const services = values(p.services);
  const serviceName = name => AccessLabels.service[name] || name;
  const unavailable = services.filter(s => s.commands?.status === 'Missing');
  const unresolved = [...unknown, ...rolesUnknown, ...grants.filter(g => g.status === 'Unverified').map(grantName),
    ...services.filter(s => s.commands?.status === 'Unverified').map(s => serviceName(s.name) + ' commands')];
  const missingGrants = grants.filter(g => g.status === 'Missing').map(grantName);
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
      {p.authMode === 'AppOnly' && !directory && p.servicePermissions == null &&
        <p className="muted">This run recorded Microsoft Graph permissions only. Check the setup log for Exchange, Purview and directory role warnings.</p>}
      {missingGrants.length > 0 && <p className="shell-warning">Missing application permissions · {missingGrants.join(', ')}</p>}
      {unresolved.length > 0 && <p className="shell-warning">Could not verify · {unresolved.join(', ')}. Check the setup log before changing access.</p>}
      {unavailable.map(s => <p key={s.name} className="shell-warning">{serviceName(s.name)} commands unavailable · {values(s.commands.missing).join(', ')}</p>)}
      {missing.length > 0 && <p className="shell-warning">Missing Graph permissions · {missing.join(', ')}</p>}
      {rolesMissing.length > 0 && <p className="shell-warning">Missing Entra roles · {rolesMissing.join(', ')}</p>}
      {failed.length > 0 && <p className="shell-warning">Sign-in failed · {failed.join(', ')}</p>}
      {directory?.checked && roles.length > 0 && directory.note && <p className="muted">{directory.note}</p>}
      <p className="muted">Sign-in and command availability are separate checks. Review collection results to see what returned data.</p>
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
        const sectionGrants = values(scope?.servicePermissions);
        const commandChecks = sectionServices.filter(s => s.commands);
        const graphUnknown = values(scope?.unverified);
        const deficit = gap.length || roleGap.length || sectionGrants.some(g => g.status === 'Missing') ||
          sectionServices.some(s => ['Failed','NotInstalled'].includes(s.status) || s.commands?.status === 'Missing');
        const unverified = graphUnknown.length || sectionRoles.some(r => r.assigned == null) ||
          sectionGrants.some(g => g.status === 'Unverified') ||
          sectionServices.some(s => s.status === 'NotAttempted' || s.commands?.status === 'Unverified');
        const state = deficit ? 'Deficit' : unverified || scope?.ok === false ? 'Unverified'
          : prerequisites.length ? 'Manual review' : scope?.ok === true ? 'No reported deficit' : 'Unknown';
        return <details key={section}><summary><span>{section}</span><span>{state}</span></summary>
          <p>{scope?.required == null ? 'Unknown Graph permissions' : ReportAssessment.count(required.length, 'Graph permission')} required
            · {summary(scope?.missing)} missing
            {sectionRoles.length > 0 && <> · {ReportAssessment.count(sectionRoles.length, 'Entra role')} required · {roleGap.length} missing</>}</p>
          <AccessGroup title="Graph permissions" rows={[...new Set([...required,...gap])].map(name =>
            [name, <code>{name}</code>, gap.includes(name) ? 'Missing' : graphUnknown.includes(name) ? 'Unverified' : granted.includes(name.toLowerCase()) ? 'Granted' : 'Unconfirmed'])}/>
          <AccessGroup title="Exchange and Purview application permissions" rows={sectionGrants.map(g =>
            [g.service, grantName(g), g.status])}/>
          <AccessGroup title="Entra roles" rows={sectionRoles.map(r =>
            [r.name, r.name, roleGap.includes(r.name) ? 'Missing' : AccessLabels.role(r.assigned)])}/>
          <AccessGroup title="Service sign-ins" rows={sectionServices.map(s =>
            [s.name, serviceName(s.name), AccessLabels.signIn[s.status] || s.status])}/>
          <AccessGroup title="Workload commands" rows={commandChecks.map(s =>
            [s.name, serviceName(s.name), s.commands.status === 'Missing' ? 'Unavailable · ' + values(s.commands.missing).join(', ') : s.commands.status])}/>
          <AccessGroup title="Other requirements" rows={prerequisites.map(text => [text, text, 'Not verified by the tool'])}/>
        </details>;
      })}
      {!sections.length && <p>No section details were recorded.</p>}
      {['required','granted','missing','unverified'].map(k => p[k] != null && <details key={k}>
        <summary>All {k} Graph permissions ({summary(p[k])})</summary>
        {values(p[k]).map(name => <p key={name}><code>{name}</code></p>)}
      </details>)}
    </div>
  </>;
}
