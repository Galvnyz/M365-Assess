// Tenant → AI agents: agents with an identity in Entra ID, and who is responsible for each (#1484).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const headers = ['DisplayName','AppId','Origin','Enabled','PermissionTier','ApplicationPermissions','DelegatedPermissions','DirectoryRoles','CreatedDateTime','LastSignInDateTime','SignInDataStatus','ObjectId',
  'AgentBlueprint','AgentBlueprintOrigin','AgentBlueprintAccess','AgentCreatedBy','AgentOwners','AgentSponsors','AgentMicrosoftStatus','AgentDataStatus'];
const agent = (DisplayName, patch = {}) => ({DisplayName, Origin:'Agent identity', Enabled:'True', PermissionTier:'None', CreatedDateTime:'2025-06-01T00:00:00Z', SignInDataStatus:'Available',
  AgentBlueprint:'Copilot Studio', AgentBlueprintOrigin:'Microsoft', AgentDataStatus:'Available', ...patch});
const rows = [
  {DisplayName:'Vendor Mailer', Origin:'Outside publisher', Enabled:'True', PermissionTier:'Tier 1', ApplicationPermissions:'Mail.Send'},
  agent('Helper', {AgentSponsors:'ana@example.test', AgentOwners:'Automation (app); ana@example.test', LastSignInDateTime:'2025-08-01T00:00:00Z'}),
  agent('Helper', {AgentOwners:'Automation (app)', CreatedDateTime:'2026-01-10T00:00:00Z'}),
  agent('Mail agent', {PermissionTier:'Tier 1', ApplicationPermissions:'Mail.ReadWrite', AgentSponsors:'Sales leads (group)', Enabled:'False', LastSignInDateTime:'2026-01-12T00:00:00Z'}),
  agent('Vendor agent', {AgentBlueprint:'Vendor Mailer', AgentBlueprintOrigin:'Outside publisher', AgentBlueprintAccess:'Mail.Send; User.Read.All', AgentSponsors:'ben@example.test',
    AgentMicrosoftStatus:'DisabledDueToViolationOfServicesAgreement'}),
];
function withApps(list, columns = headers) {
  const data = structuredClone(fixture());
  data.assessedAt = '2026-01-15T12:00:00Z';
  data.reportExtras = {schemaVersion:'1.0', run:{includeReportSources:true}, references:[], sources:[{sourceId:'s1', fileName:'06b-Enterprise-Apps.csv', section:'Identity', collector:'Enterprise Apps',
    status:'Complete', availability:'Available', sha256:'a'.repeat(64), rowCount:list.length, headers:columns, rows:list.map(row => columns.map(h => row[h] ?? ''))}]};
  return data;
}
const tiles = doc => Object.fromEntries([...doc.querySelectorAll('.inv-quick .inv-tile')].map(b => [b.querySelector('span').textContent, b.querySelector('strong').textContent]));
const names = doc => [...doc.querySelectorAll('.inv-table tbody td:first-child')].map(el => el.textContent);

test('the page lists the agents, counts what needs a look and names who is responsible', async t => {
  const {doc, get, wait, button} = await candidate(t, withApps(rows), '#ai-agents');
  await wait(() => get('.inv-table'));
  assert.equal(get('.inv-tab, .assess-tabs [aria-pressed=true]').textContent, 'AI agents4');
  assert.deepEqual(names(doc), ['Helper','Helper','Mail agent','Vendor agent'], 'other apps stay out');
  assert.deepEqual(tiles(doc), {'No person responsible':'1', 'High access':'2', 'Blueprint from outside':'1', 'Created in the last 30 days':'1', 'Last sign-in over 90 days ago':'1'});
  assert.match(get('.inv').textContent, /3 of 4 are made from one blueprint, Copilot Studio\. Many share a name: there are 3 different names\./);
  const cells = [...doc.querySelectorAll('.inv-table tbody tr')].map(tr => [...tr.children].map(td => td.textContent));
  assert.deepEqual(cells.map(c => c[2]), ['ana@example.test', 'No one', 'Sales leads (group)', 'ben@example.test'], 'an app that owns an agent is not a person');
  assert.deepEqual(cells.map(c => c[5]), ['2025-08-01', 'None recorded', '2026-01-12', 'None recorded']);
  assert.deepEqual(cells.map(c => c[6]), ['On', 'On', 'Turned off', 'Turned off by Microsoft']);
  assert.match(cells[3][1], /Its blueprint holds Mail\.Send, which an agent can inherit\./);

  button('No person responsible').click();
  await wait(() => names(doc).length === 1);
  button('No person responsible').click();
  await wait(() => names(doc).length === 4);
  button('Vendor agent').click();
  await wait(() => get('.inv-record'));
  assert.match(get('.inv-record').textContent, /What its blueprint can do.*from Vendor Mailer\. This report does not read whether it does\..*Can send mail as anyone/);
});

test('without agents there is no page, and owners that were not read are not called missing', async t => {
  const none = await candidate(t, withApps(rows.slice(0, 1)), '#inventory');
  await none.wait(() => none.get('.inv'));
  assert.equal(none.button('AI agents'), undefined);

  const {doc, get, wait} = await candidate(t, withApps(rows.map(row => ({...row, AgentDataStatus:row.AgentDataStatus && 'Unavailable', AgentOwners:'', AgentSponsors:''}))), '#ai-agents');
  await wait(() => get('.inv-table'));
  assert.equal(tiles(doc)['No person responsible'], '—');
  assert.equal(doc.querySelector('.inv-table tbody tr td:nth-child(3)').textContent, 'Not collected');
  assert.match(get('.inv').textContent, /can’t say who is responsible/);

  // A file from an older version has the agents without the new columns.
  const older = await candidate(t, withApps(rows, headers.slice(0, 12)), '#ai-agents');
  await older.wait(() => older.get('.inv-table'));
  assert.equal(tiles(older.doc)['No person responsible'], '—');
  assert.equal(names(older.doc).length, 4);
});
