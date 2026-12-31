// The chapters of the full PDF report that describe the tenant and the run itself.
function fullDocumentTenant(w, props, goals) {
  const {model, overrides, sections} = props;
  const {data} = model;
  const {el, table, listed} = w;
  const show = key => !overrides?.hiddenElements?.includes('appendix-' + key);
  const count = ReportAssessment.count;
  const goal = (text, id) => goals.push([text,id]);
  const day = t => t == null ? null : new Date(t).toISOString().slice(0,10);
  // A part appears only when it has something to say.
  const titled = (title, pairs) => {
    if (!pairs.some(([,value]) => value != null && value !== '')) return;
    w.part(title);
    w.facts(w.main,pairs);
  };
  const labelled = (values, labels) => Object.entries(values || {}).map(([key,value]) =>
    [labels?.[key] || ReportAssessment.label(key),value == null || typeof value === 'object' ? null : String(value)]);

  const {rows:indicators, hits, state} = ReportBriefing.hunt(model);
  const signs = indicators.filter(row => !row.hidden);
  if (signs.length) {
    goal('See the signs of compromise that were checked',w.chapter('Signs of compromise',{
      detected:hits.length + ' of ' + briefCheckCount(indicators.length) + ' flagged something. A flag is a reason to look, not proof. Confirm with the people involved whether each event was expected.',
      inconclusive:'Some checks could not examine everything, so nothing found is not a clean result.',
      clear:'Nothing was found within the scope of these checks. That is not proof that the tenant is uncompromised.',
    }[state]));
    for (const row of [...signs.filter(row => hits.includes(row)),...signs.filter(row => !hits.includes(row))]) fullDocumentCheck(w,model,row);
  }

  if (!data.redacted) {
    goal('See how the tenant is set up',w.chapter('Your tenant','What the assessment read about the organization, its accounts and its services.'));
    const extras = data.reportExtras?.schemaVersion === '1.0' ? data.reportExtras.inventory : null;
    if (show('tenant')) titled('Directory',labelled({...data.tenant?.[0],SecurityDefaultsEnabled:extras?.securityDefaultsEnabled ?? data.tenant?.[0]?.SecurityDefaultsEnabled},tenantLabels.directory));
    const users = {...data.users?.[0],...extras?.users};
    titled('Accounts',labelled(Object.fromEntries(Object.keys(tenantLabels.accounts).map(key => [key,users[key]])),tenantLabels.accounts));
    if (show('mfa-coverage')) {
      const {mfaStats:mfa} = data;
      if (mfa?.total > 0) titled('How people confirm their sign-in (MFA)',[
        ...Object.entries(tenantLabels.strength).map(([key,label]) => [label,mfa[key] == null ? null : mfa[key] + ' of ' + mfa.total + ' accounts']),
        ['Administrators',mfa.admins],['Administrators without MFA',mfa.adminsWithoutMfa],['Registered but not able to use MFA',mfa.registeredNotCapable],
        ['Left out because they cannot do MFA',mfa.excluded ? mfa.excluded + (mfa.excludedReasons ? ' (' + mfa.excludedReasons + ')' : '') : null]]);
      titled('Registration for MFA and password reset',Object.entries(extras?.registration || {}).map(([key,rate]) => [tenantLabels.registration[key] || ReportAssessment.label(key),
        rate?.known > 0 ? rate.yes + ' of ' + rate.known + ' accounts' + (rate.unknown ? ', ' + rate.unknown + ' unknown' : '') : null]));
    }
    // One row for each role, the most powerful one first.
    const holders = new Map();
    for (const {RoleName:role, MemberDisplayName:name} of Array.isArray(data['admin-roles']) ? data['admin-roles'] : [])
      holders.set(role,new Set([...(holders.get(role) || []),name || 'Name not recorded']));
    const roles = ReportReach.order(holders.keys()).map(RoleName => ({RoleName, MemberDisplayName:[...holders.get(RoleName)].join(' · ')}));
    for (const [key, title, items, columns] of [
      ['licenses','Licenses',data.licenses,{License:'License',Assigned:'Assigned',Total:'Total'}],
      ['privileged-roles','Administrator roles',roles,{RoleName:'Role',MemberDisplayName:'Held by'}],
      ['email-auth','Email authentication',data.dns,{Domain:'Domain',SPF:'SPF',DKIMStatus:'DKIM',DMARC:'DMARC',DMARCPolicy:'DMARC policy'}],
    ]) {
      if (!show(key) || !Array.isArray(items) || !items.length) continue;
      w.part(title);
      listed(w.main,Object.values(columns),items.map(item => Object.keys(columns).map(k => ReportAssessment.text(item?.[k]) || null)));
    }
    titled('Mailboxes',labelled(data.mailboxSummary));
    titled('Mail flow',labelled(data.mailflowStats,tenantLabels.mailFlow));
    titled('SharePoint and OneDrive',labelled(data.sharepointConfig,tenantLabels.sharepoint));
    titled('Devices',labelled(data.deviceStats));
    if (show('hybrid-sync')) titled('On-premises sync',labelled(data.adHybrid,tenantLabels.sync));
  }

  const {policies, label} = CaAnalysis.inventory(model);
  const names = Array.isArray(data.ca) ? data.ca : [];
  if (show('ca-policies') && !data.redacted && (policies.length || names.length)) {
    goal('See what each sign-in policy does',w.chapter('Conditional Access policies','These policies decide who can sign in, from where and with what proof.' +
      (policies.length ? ' Settings that a policy does not use are left out.' : ' The details of each policy are in the interactive report.')));
    if (policies.length) for (const p of policies) {
      const a = el(w.main,'article');
      el(a,'h4',p.name);
      const unused = ['Not configured','None','Not recorded'];
      table(a,['Setting','Value'],CaAnalysis.describe(p,label).flatMap(({title, pairs}) => pairs.filter(([,value]) => !unused.includes(value))
        .map(([key,value]) => [title === 'Policy' || title === key ? key : title + ': ' + key.toLowerCase(),[].concat(value).slice(0,fullDocumentLimit).join('\n')])),{widths:['34%'],className:'long'});
    } else listed(w.main,['Policy','State'],names.map(p => [p.DisplayName,CaAnalysis.states[p.State] || p.State]));
  }

  const outside = !data.redacted && sections?.inventory?.some(({set}) => set.id === 'outside-access') ? ReportOutside.build(model) : [];
  if (outside.length) {
    goal('See who has access from outside',w.chapter('Outside access','Every outside organization or person with a way into the tenant, the most powerful access first.'));
    listed(w.main,['Outside party','Highest access','Ways in','Last used'],outside.map(party => [party.name,party.$access,party.$types.join(', '),
      day(party.$last) || (party.paths.some(p => p.dated) ? 'No use recorded' : 'Not recorded')]),{widths:['30%','25%','30%']});
    const strong = outside.filter(party => party.$level < 2);
    // A partner group can hold nearly every role, so only the most powerful ones are named.
    const most = 12;
    const allows = p => p.type !== 'Partner group' || typeof p.detail !== 'string' ? p.detail : p.detail.split(' · ').map(part => {
      const names = ReportReach.order(part.split(', '));
      return names.length > most + 1 ? names.slice(0,most).join(', ') + ' and ' + (names.length - most) + ' more' : part;
    }).join(' · ');
    if (strong.length) {
      w.part('Access that deserves a closer look');
      for (const party of strong.slice(0,fullDocumentLimit)) {
        const a = el(w.main,'article');
        el(a,'h4',party.name);
        el(a,'p',party.$access + '. ' + party.$why);
        listed(a,['Way in','Name','What it allows','Added','Last used'],party.paths.map(p => [p.type,p.name,allows(p),day(p.added),day(p.used)]),{widths:['14%','24%','36%','13%'],className:'evidence'});
      }
      w.more(w.main,strong.length,'more parties');
    }
  }

  const agents = data.redacted ? [] : ReportAgents.list(model);
  if (agents.length) {
    const known = agents.filter(ReportAgents.read), alone = known.filter(row => !ReportAgents.people(row).length);
    goal('See which AI agents have access',w.chapter('AI agents','Agents with their own identity in Entra ID. They can hold access like an app, so each one needs a person who is responsible.'));
    w.facts(w.main,[['Agents',agents.length.toLocaleString()],['With high access',agents.filter(ReportAgents.strong).length.toLocaleString()],
      ['Without a responsible person',known.length ? alone.length.toLocaleString() : 'Not collected'],
      ['Created in the 30 days before the assessment',agents.filter(row => ReportAgents.recent(model,row,30)).length.toLocaleString()]]);
    w.part('Blueprints');
    w.text('A blueprint is the template that an agent is made from. Turning it off stops all its agents.');
    listed(w.main,['Blueprint','Published by','Agents','Without a responsible person'],ReportAgents.blueprints(agents).map(({name, origin, rows}) =>
      [name,origin || null,rows.length.toLocaleString(),rows.some(ReportAgents.read) ? rows.filter(row => alone.includes(row)).length.toLocaleString() : 'Not collected']),{widths:['46%','20%']});
    const strong = agents.filter(ReportAgents.strong);
    if (strong.length) {
      w.part('Agents with high access');
      listed(w.main,['Agent','Highest access','Responsible','Last sign-in'],strong.map(row => {
        const {high, label, why} = ReportPermissions.app(row), passed = ReportAgents.inherited(row).filter(p => p.effect);
        return [row.DisplayName,[high && label + ': ' + why + '.',passed.length && 'Its blueprint can ' + ReportPermissions.say(passed[0]) + ', which an agent can inherit.'].filter(Boolean).join('\n'),
          ReportAgents.responsible(row),inventorySignIn.value(row)];
      }),{widths:['24%','42%','20%'],className:'long'});
    }
  }

  const value = ReportValue.read(model), {seats, subscriptions, usage} = ReportSeats.read(model);
  if (value || seats || subscriptions.length || usage) {
    goal('See which paid features and seats are not used',w.chapter('License use','Which features in the licenses are in use, and which seats may not be needed.'));
    if (value?.features.length) {
      w.part('Features');
      if (!value.licensesRead) w.text('The licenses could not be read, so this list can include features that the organization does not own.');
      listed(w.main,['Feature','Result','What was found','Effort'],[...value.features].sort((x,y) => fullDocumentUse.indexOf(x.result) - fullDocumentUse.indexOf(y.result))
        .map(f => [f.name,f.result,f.evidence,f.result === 'In use' ? null : ReportValue.efforts[f.effort]]),{widths:['28%','15%','38%']});
    }
    if (seats?.products.length) {
      w.part('Seats to review');
      w.text('Look at each seat before you remove it. A shared mailbox, a service account or someone on leave can need its license. An account can count in more than one column.');
      const n = list => list?.length || 0;
      listed(w.main,['Product','Seats','Not assigned','On disabled accounts','No sign-in for ' + seats.inactiveDays + ' days'],seats.products.map(p =>
        [p.name,p.seats,p.unassigned || 0,seats.accountsRead ? n(p.disabled) : 'Not checked',seats.accountsRead && seats.signInRead ? n(p.inactive) : 'Not checked']),{widths:['36%']});
    }
    if (subscriptions.length) {
      w.part('Renewal and end dates');
      listed(w.main,['Product','Seats','What happens','Date'],subscriptions.map(item => [item.name + (item.trial ? ' (trial)' : ''),item.seats,ReportSeats.next(item),ReportSeats.day(item.date)]),{widths:['42%','12%']});
    }
    if (usage?.rows.length) {
      w.part('Active users');
      listed(w.main,['Service','Users','Active users'],usage.rows.map(row => [row.area + ': ' + row.service,row.users,row.active]),{widths:['56%']});
    }
  }

  const scores = ReportSecureScore.read(model), differences = ReportSecureScore.differences(model).filter(row => !row.hidden), score = data.score?.[0];
  if (scores || differences.length || score) {
    goal('See what Microsoft measures',w.chapter('Microsoft Secure Score','Microsoft’s own score for the tenant. It does not count in the pass rates of this report.'));
    if (score) w.facts(w.main,[['Score',score.Percentage ? score.Percentage + '%' : null],['Points',score.CurrentScore ? score.CurrentScore + ' of ' + score.MaxScore : null],['Published',day(ReportInventory.time(score.CreatedDateTime))]]);
    if (differences.length) {
      w.part('Different answers');
      w.text('For these settings, Microsoft and this assessment disagree. One of the two is wrong or measures something else, so check the setting before you act.');
      w.pointing(w.main,['Check','This assessment','Microsoft'],differences.map(row => ['check-' + row.instanceId,row.setting || row.checkId,ReportModel.resultLabel(row),ReportSecureScore.said(row.microsoft)]),{widths:['38%','18%']});
    }
    for (const area of scores || []) {
      w.part((area.label || area.id) + ' items');
      w.text(area.full.length + ' of ' + count(area.items.length,'item') + ' at full points. Source: ' + area.from + '.');
      listed(w.main,['Item','Points','What Microsoft saw'],[...area.open,...area.full].map(item => [item.title,ReportSecureScore.number(item.points) + ' of ' + ReportSecureScore.number(item.maxPoints),
        area.id === 'Devices' && item.exposedDevices != null ? item.exposedDevices + ' of ' + item.devices + ' devices exposed' : item.status]),{widths:['52%','15%']});
    }
  }

  const {drift, all:changes} = ReportChanges.index(model), items = data.redacted ? null : ReportInventoryChanges.index(model);
  if (!data.redacted && (changes.length || items?.all.length)) {
    goal('See what changed since the last assessment',w.chapter('Changes since the last assessment',[drift?.label && 'Compared with ' + (/^auto_/.test(drift.label) ? 'the previous run' : drift.label),day(ReportInventory.time(drift?.timestamp))].filter(Boolean).join(' · ')));
    if (drift?.incomplete) w.text('The comparison is incomplete. A missing record may only be unread.');
    if (items?.all.length) {
      w.part('Accounts, access and devices');
      listed(w.main,['Name','Change','What changed','Details'],items.all.map(row => [row.name,row.change,row.what,
        [].concat(row.details || []).map(d => ReportInventoryChanges.field(d.field) + ': ' + ReportInventoryChanges.describe(row,d)).join('\n') || row.access]),{widths:['26%','12%','24%'],className:'long'});
    }
    if (changes.length) {
      w.part('Check results');
      listed(w.main,['Check','Change','Before','Now'],changes.map(({change}) => [change.Setting || change.CheckId,ReportChanges.name(change),
        [ReportModel.statusLabel(change.PreviousStatus),ReportChanges.text(change.PreviousValue)].filter(Boolean).join('\n'),
        [ReportModel.statusLabel(change.CurrentStatus),ReportChanges.text(change.CurrentValue)].filter(Boolean).join('\n')]),{widths:['30%','14%'],className:'long'});
    }
  }

  const {defs, initial, summary} = ReportCompliance.catalog(model);
  const mapped = [...defs.values()].map(def => ({def, stats:summary(def.id)})).filter(({stats}) => stats.total);
  if (mapped.length) {
    goal('See the results for a standard, such as CIS or NIST',w.chapter('Results by framework','How the checks in this report relate to security standards. They cover technical settings in Microsoft 365 only, so a high pass rate is not proof of compliance.'));
    w.table(w.main,['Framework','Checks','Passed','Failed','Warning','Review','Pass rate'],mapped.map(({def, stats}) => [def.full || def.id,stats.total,stats.counts.Pass,
      stats.counts.Fail,stats.counts.Warning,stats.counts.Review,rate(stats)]),{widths:['40%']});
    // Control by control only for the standards that matter here. For all of them it is a book of its own.
    const chosen = [].concat(data.applicableFrameworks || []).filter(id => defs.has(id) && summary(id).total);
    for (const id of chosen.length ? chosen : [initial].filter(id => id && summary(id).total)) {
      w.part('Control by control: ' + (defs.get(id).full || id));
      const {buckets} = ReportCompliance.project(model,{id, mode:'controls'});
      table(w.main,['Control','Checks and results'],buckets.map(({key, rows}) => [key || 'Not given',td => {
        for (const row of rows.filter(row => !row.hidden)) {
          const p = el(td,'p');
          el(p,'b',ReportModel.resultLabel(row),String(row.status).toLowerCase());
          p.append(' ');
          w.link(p,'check-' + row.instanceId,row.setting || row.checkId);
        }
      }]),{widths:['22%'],className:'long'});
    }
    const sectioned = mapped.map(({def}) => ({def, buckets:def.groupBy ? ReportCompliance.project(model,{id:def.id}).buckets : []})).filter(({buckets}) => buckets.length);
    if (sectioned.length) w.part('Sections of each framework');
    for (const {def, buckets} of sectioned) {
      w.add('h4',def.full || def.id);
      if (def.desc) w.text(def.desc);
      w.table(w.main,['Section','Checks','Passed','Failed','Pass rate'],buckets.map(({key, label, stats}) => {
        const code = ReportCompliance.familyCode(def,key);
        return [code && code !== label ? code + ' · ' + label : label,stats.total,stats.counts.Pass,stats.counts.Fail,rate(stats)];
      }),{widths:['56%']});
    }
  }

  const coverage = ReportCoverage.project(model);
  goal('Know what the assessment could not see',w.chapter('What was and was not collected',ReportCoverage.headline(coverage) + '. A missing result is not a pass.'));
  if (coverage.sections.length) table(w.main,['Section','Result','Collected in full','Missing or limited'],coverage.sections.map(({label, state, collected, gaps, unread}) => [label,
    ReportCoverage.states[state].label,collected.map(s => s.name).join(', ') || 'None',
    [...gaps.map(s => s.name + ': ' + ReportCoverage.states[s.state].label.toLowerCase() + (s.reason ? '. ' + s.reason : '')),unread.length && count(unread.length,'check') + ' not assessed'].filter(Boolean).join('\n') || 'Nothing']),
  {widths:['17%','15%','32%'],className:'long'});
  if (coverage.sections.length) for (const [title, list] of [['Not in this run',coverage.missing],['Optional sections that were not requested',coverage.optional]])
    if (list.length) w.text(title + ': ' + list.join(', ') + '.');
  const waiting = ReportSetup.groups(model,coverage.unread);
  if (waiting.steps.length) {
    w.part('Steps that fill the gaps');
    for (const {step, rows} of waiting.steps) {
      const a = el(w.main,'article');
      el(a,'h4',step.title);
      el(a,'p',step.action + ' This gives ' + count(rows.length,'check') + ' a result.');
      if (step.command) el(a,'pre',step.command);
      if (step.role) el(a,'p','Who can do it: ' + step.role);
    }
  }
  if (model.warnings.length) { w.part('Notes about the sources'); const ul = el(w.main,'ul'); for (const text of model.warnings) el(ul,'li',text); }
  const printed = ['roles','licenses'];
  const long = data.redacted ? [] : (sections?.inventory || []).filter(({set}) => !set.joined && !printed.includes(set.id)).map(({set, src}) => [set.label,ReportInventory.count(model,src,set.keep)]);
  if (long.length) {
    w.part('Lists that are not in this document');
    w.text('These lists are too long to read on paper. The interactive report has them under Tenant, where you can search and filter them.');
    table(w.main,['List','Records'],long.map(([label, n]) => [label,n?.toLocaleString()]),{widths:['70%']});
  }
  if (model.sources.length) {
    w.part('Source files');
    table(w.main,['File','State','Records'],model.sources.map(s => [s.fileName,s.availability,s.rowCount]),{widths:['60%'],className:'evidence'});
  }
}
const fullDocumentUse = ['Not in use','Partly set up','In use','Not verified'];
