// Exposures that start from the devices Intune manages. Exposures.jsx builds the list
// and hands over its helpers, so every rule states a fact the same way.
const ReportDeviceExposures = ({lower, yes, plural, joined, staleDays, fact, inventory, entry, activity}) => {
  // The person a device is assigned to decides which policies and apps it gets.
  function deviceUsers(f) {
    if (!f.devices.rows?.length || !f.users.rows) return null;
    const users = new Map(f.users.rows.map(r => [lower(r.UserPrincipalName), r]));
    const roleOf = ReportReach.roles(f.model);
    const found = f.devices.rows.map(d => {
      const user = users.get(lower(d.UserPrincipalName));
      if (!d.UserPrincipalName) return {d, nobody: !d.UserDisplayName};
      if (!user) return {d, gone: true};
      if (!yes(user.AccountEnabled)) return {d, user, off: true};
      const idle = activity(f, user);
      return {d, user, idle: idle > staleDays && idle, admin: roleOf(user).admin, unlicensed: ReportInventory.num(user.LicenseCount) === 0};
    });
    const reasons = [['admin', 'to an administrator account', x => 'Administrator: ' + x.admin], ['off', 'to a disabled account', () => 'Disabled account'],
      ['gone', 'to an account that no longer exists', () => 'Account no longer exists'],
      ['idle', 'to an account with no sign-in in ' + staleDays + ' days', x => x.idle === Infinity ? 'Never signed in' : 'Last sign-in ' + x.idle + ' days ago'],
      ['unlicensed', 'to an account with no license', () => 'No license'], ['nobody', 'to nobody', () => 'No user recorded']];
    const flagged = found.filter(x => reasons.some(([key]) => x[key]));
    if (!flagged.length) return null;
    const parts = reasons.map(([key, text]) => [found.filter(x => x[key]), text]).filter(([list]) => list.length);
    const serious = flagged.some(x => x.admin || x.off || x.gone || x.idle);
    return {
      id: 'device-users', area: 'devices', level: serious ? 'medium' : 'low', count: flagged.length,
      sentence: flagged.length + ' of ' + plural(found.length, 'managed device') + (flagged.length === 1 ? ' is' : ' are') + ' assigned to an account that needs a second look, or to nobody.',
      chain: parts.map(([list, text]) => fact(plural(list.length, 'device is', 'devices are') + ' assigned ' + text + '.', null, f.devices.src,
        inventory('devices', list.map(x => x.d), 'Devices assigned ' + text))),
      whoLabel: 'Devices', clear: '', who: reasons.flatMap(([key]) => flagged.filter(x => reasons.find(([k]) => x[k])[0] === key))
        .map(x => entry(x.d.DeviceName || 'Unnamed device', [x.d.UserDisplayName || x.d.UserPrincipalName, ...reasons.filter(([key]) => x[key]).map(([, , text]) => text(x))], 'devices', x.d)),
      fix: 'Retire devices that nobody uses and reassign the others to the person who has them. Administrators should use a separate everyday account on their own device.',
      certainty: f.roles.rows ? 'Proven' : 'Likely',
      note: [!f.roles.rows && 'Admin roles are not in this run, so administrator accounts cannot be told apart.',
        parts.some(([, text]) => text === 'to nobody') && 'Shared and kiosk devices often have no user by design.'].filter(Boolean).join(' '),
    };
  }

  // The settings that most devices fail. One device can fail several, so the counts
  // overlap. The same setting can come once for each platform.
  function failingSettings(rows) {
    const totals = new Map();
    for (const row of rows || []) {
      const count = ReportInventory.num(row.NotCompliant) || 0;
      if (count) totals.set(row.Setting, (totals.get(row.Setting) || 0) + count);
    }
    return [...totals].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]));
  }

  // Secure Score writes "3/120 exposed device(s)" on each item that Defender for Endpoint measures.
  const defenderDevices = rows => Math.max(0, ...(rows || []).filter(r => /^scid_/i.test(r.ActionName))
    .map(r => Number(/\/(\d+) exposed device/.exec(ReportAssessment.text(r.ImplementationStatus))?.[1] || 0)));

  function compliance(f) {
    const required = f.check('CA-DEVICE-001');
    if (!f.devices.rows?.length || required?.status !== 'Fail') return null;
    const total = f.devices.rows.length;
    const failing = f.devices.rows.filter(d => /^noncompliant$/i.test(d.ComplianceState));
    if (failing.length * 2 < total) return null;
    const settings = failingSettings(f.complianceSettings.rows).slice(0, 3);
    const [top] = settings;
    const seen = defenderDevices(f.scoreActions.rows);
    return {
      id: 'compliance', area: 'devices', level: failing.length * 4 >= total * 3 ? 'high' : 'medium', count: failing.length,
      sentence: failing.length + ' of ' + plural(total, 'managed device') +
        (failing.length === 1 ? ' is' : ' are') + ' not compliant, and no sign-in policy depends on compliance.' +
        (top ? ' Most often they fail “' + top[0] + '”.' : ''),
      chain: [fact(failing.length + ' of ' + total + ' devices report as not compliant.', null, f.devices.src,
        inventory('devices', failing, 'Devices that are not compliant')),
        top && fact('The settings that fail most are ' + joined(settings.map(([name, count]) => '“' + name + '” (' + plural(count, 'device') + ')')) + '.', null, f.complianceSettings.src),
        fact('No Conditional Access policy requires a compliant device.', required),
        seen > total && fact('Defender for Endpoint sees at least ' + plural(seen, 'device') + ', and Intune manages ' + total + '. The others have no compliance result at all.', null, f.scoreActions.src),
      ].filter(Boolean),
      who: failing.filter(d => d.DeviceName).map(d => entry(d.DeviceName, [d.UserDisplayName && 'Used by ' + d.UserDisplayName], 'devices', d)), whoLabel: 'Devices', clear: 'No user recorded',
      fix: (top ? 'Start with “' + top[0] + '”: correct the devices, or the policy if healthy devices fail it.' : 'Correct the compliance policy until healthy devices pass.') +
        ' Then require a compliant device at sign-in, starting in report-only mode.',
      certainty: 'Proven', note: top ? 'A device can fail more than one setting, so the counts overlap.' : 'This run has no counts for each compliance setting, so the cause is not known.',
    };
  }

  return {compliance, deviceUsers};
};
