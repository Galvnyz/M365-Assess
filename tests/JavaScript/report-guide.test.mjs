import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

test('The guide opens from the header, covers every page in the report and leads to them', async t => {
  const {doc,get,wait,button} = await candidate(t);
  const link = get('.masthead .guide-link');
  assert.equal(link.textContent,'How to use');
  link.click();
  await wait(() => get('.guide'));
  assert.equal(link.getAttribute('aria-current'),'page');
  assert.equal(get('.guide h1').textContent,'How to use this report');
  assert.deepEqual([...doc.querySelectorAll('#guide-pages ~ dl dt')].map(el => [...el.children].map(part => part.textContent)),
    [['Briefing'],['Findings'],['Actions','Tab on Findings'],['Conditional Access'],['Compliance'],['Details','Icon beside Export']]);
  const missing = get('.guide-missing').textContent;
  for (const label of ['SharePoint','Inventory','Changes']) assert.ok(missing.includes(label + ' (needs '), label);
  assert.equal(doc.querySelectorAll('.guide-steps li').length,5);
  button('See what was collected').click();
  await wait(() => get('.assess [aria-pressed=true]')?.textContent === 'Collection');
});

test('The guide opens from its address and leaves out steps for pages this run lacks', async t => {
  const data = fixture();
  data.findings = [];
  data.assessmentDecisions = null;
  const {doc,get,wait} = await candidate(t,data,'#guide');
  await wait(() => get('.guide'));
  assert.deepEqual([...doc.querySelectorAll('.guide-steps h3')].map(el => el.textContent),['Check the scope','Save your work']);
  assert.ok(get('.guide-missing').textContent.includes('Findings (needs check results)'));
});
