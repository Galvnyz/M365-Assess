// AI agents that have an identity of their own in Entra ID (#1484). They are rows of the enterprise
// app inventory, and the Agent columns say where each one comes from and who is responsible.
const ReportAgents = (() => {
  const file = '06b-Enterprise-Apps.csv';
  const is = row => /^agent identity$/i.test(row.Origin);
  const split = text => ReportPermissions.split(text);
  // Owners and sponsors are read together. Without them, "no one" would be a guess.
  const read = row => /^available$/i.test(row.AgentDataStatus);
  // An app can own an agent, but it can't answer for it. A group can sponsor one.
  const people = row => [...new Set([...split(row.AgentSponsors), ...split(row.AgentOwners)])].filter(name => !/ \(app\)$/.test(name));
  const inherited = row => ReportPermissions.list(split(row.AgentBlueprintAccess));
  const strong = row => ReportPermissions.app(row).high || inherited(row).some(p => p.effect);
  const state = row => row.AgentMicrosoftStatus && !/^notdisabled$/i.test(row.AgentMicrosoftStatus) ? 'Turned off by Microsoft'
    : row.Enabled && !ReportInventory.yes(row.Enabled) ? 'Turned off' : row.Enabled ? 'On' : '';
  const responsible = row => people(row).join(', ') || (read(row) ? 'No one' : 'Not collected');
  const outside = row => /^outside publisher$/i.test(row.AgentBlueprintOrigin);
  const recent = (model, row, days) => {
    const created = ReportInventory.time(row.CreatedDateTime);
    return created != null && ReportInventory.asOf(model) - created <= days * ReportInventory.day;
  };
  const list = model => (ReportInventory.records(model, ReportInventory.source(model, file)).rows || []).filter(is);
  // The blueprints with the number of agents of each, the largest first.
  function blueprints(rows) {
    const groups = new Map();
    for (const row of rows) {
      const name = row.AgentBlueprint || 'Not recorded';
      if (!groups.has(name)) groups.set(name, {name, origin:row.AgentBlueprintOrigin, rows:[]});
      groups.get(name).rows.push(row);
    }
    return [...groups.values()].sort((a, b) => b.rows.length - a.rows.length || ReportInventory.collator.compare(a.name, b.name));
  }
  function signals(model, all) {
    const days = 90;
    return [
      ['responsible', 'No person responsible', row => read(row) && !people(row).length, undefined, false, all.some(row => is(row) && read(row)) ? undefined : {missing:'Not collected'}],
      ['strong', 'High access', strong, 'high'],
      ['outside', 'Blueprint from outside', outside],
      ['new', 'Created in the last 30 days', row => recent(model, row, 30)],
      ['unused', 'Last sign-in over ' + days + ' days ago', row => !!row.LastSignInDateTime && inventoryDays(model, days)(row.LastSignInDateTime)],
    ];
  }
  return {file, is, read, people, inherited, strong, state, responsible, outside, recent, list, blueprints, signals};
})();

function AgentHighest({row}) {
  const passed = ReportAgents.inherited(row).filter(p => p.effect);
  return <><AppHighest row={row}/>
    {passed.length > 0 && <small className="perm-why agent-inherits">Its blueprint holds <PermissionText text={passed[0].name}/>
      {passed.length > 1 && ' and ' + ReportPermissions.plural(passed.length - 1, 'more permission') + ' like it'}, which an agent can inherit.</small>}</>;
}

function AgentRecord({row}) {
  const passed = ReportPermissions.groups(ReportPermissions.split(row.AgentBlueprintAccess));
  return <>
    <AppAccess row={row} heading="What this agent can do"/>
    {passed.length > 0 && <div className="perm-access">
      <h3>What its blueprint can do</h3>
      <p>An agent can inherit these permissions from {row.AgentBlueprint}. This report does not read whether it does.</p>
      {passed.map(g => <PermissionGroup key={g.kind} {...g}/>)}
    </div>}
  </>;
}

function AgentsNotice({rows}) {
  const {length} = rows;
  const [most] = ReportAgents.blueprints(rows);
  const names = new Set(rows.map(row => row.DisplayName)).size;
  const unread = !rows.some(ReportAgents.read);
  return <p>These agents have their own identity in Entra ID and can hold access like an app.
    {length > 1 && most.rows.length > length / 2 && most.name !== 'Not recorded' && <> {most.rows.length === length ? 'All' : most.rows.length.toLocaleString() + ' of ' + length.toLocaleString()} are made from one blueprint, <b>{most.name}</b>.</>}
    {names < length && <> Many share a name: there are {names.toLocaleString()} different names.</>}
    {unread && <> Microsoft Graph did not return their owners and sponsors, so this page can’t say who is responsible.</>}</p>;
}

function AgentsAbout() {
  return <details className="inv-coverage">
    <summary>What the columns mean</summary>
    <dl className="assess-fields">
      <div><dt>Responsible</dt><dd>The sponsors and owners. A sponsor answers for what the agent is for and how long it stays. Microsoft requires at least one sponsor for each agent. An app that owns an agent does not count.</dd></div>
      <div><dt>Blueprint</dt><dd>The template that the agent is made from. Turning off a blueprint stops all agents made from it.</dd></div>
      <div><dt>Highest access</dt><dd>What the agent itself was given. If its blueprint holds strong permissions, they are named too, because an agent can inherit them.</dd></div>
      <div><dt>Last sign-in</dt><dd>From Microsoft’s sign-in report for apps. “None recorded” is not proof that nobody uses the agent.</dd></div>
    </dl>
  </details>;
}
