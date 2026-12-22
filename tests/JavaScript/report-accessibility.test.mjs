import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

test('N05 · navigation names each focused landmark and search announces the current result', async t => {
  const {doc,get,wait,win} = await candidate(t);
  const links = [...doc.querySelectorAll('nav a')];
  assert.deepEqual(links.map(link => link.textContent),
    ['Briefing','Findings','Conditional Access','Compliance']);
  for (const link of links) {
    link.focus();
    link.click();
    await wait(() => doc.activeElement === get('main'));
    assert.equal(link.getAttribute('aria-current'),'page');
    assert.equal(get('main').getAttribute('aria-label'),link.textContent);
  }
  const details = get('.shell-tools [aria-label=Details]');
  details.click();
  await wait(() => details.getAttribute('aria-current') === 'page');
  assert.equal(get('nav [aria-current]'),null);
  get('[aria-label="Search the report"]').click();
  await wait(() => get('dialog input'));
  const search = get('dialog input');
  assert.equal(doc.activeElement,search);
  search.dispatchEvent(new win.KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true}));
  await wait(() => get('dialog [role=status]').textContent.startsWith('2 of '));
  assert.equal(get('dialog .match[aria-current=true] strong').textContent,links[1].textContent);
  assert.ok(get('dialog [role=status]').textContent.includes(links[1].textContent));
});

test('N05 A02 · bulk moves and hiding the final selection preserve focus and announce counts', async t => {
  const data = fixture();
  data.assessmentDecisions = null;
  const {doc,get,wait,button} = await candidate(t,data,'#actions');
  for (const action of ['Move to Now','Hide selected']) {
    button('Select all matching').click();
    await wait(() => button(action));
    const summary = get('.work-plan [role=status]');
    assert.match(summary.textContent,/\d+ selected/);
    button(action).focus();
    button(action).click();
    await wait(() => !button(action));
    assert.equal(doc.activeElement,button('See matching checks'));
    assert.equal(doc.activeElement.getAttribute('aria-describedby'),summary.id);
    assert.doesNotMatch(summary.textContent,/selected/);
    assert.match(get('.shell-toast').textContent,/Updated 3 checks/);
  }
  assert.match(get('#plan-result-count').textContent,/0 checks/);
});

test('N05 A04 · decision form receives focus on open and restores it on cancel or save', async t => {
  const {doc,get,button,wait} = await candidate(t,fixture(),'#check/ENTRA-ENTAPP-010.1');
  await wait(() => get('dialog .ex-detail'));
  button('Plan or record decision').click();
  await wait(() => button('Accept risk'));
  for (const finish of ['Cancel','Record decision']) {
    button('Accept risk').focus();
    button('Accept risk').click();
    await wait(() => get('[name=approvedBy]'));
    assert.equal(doc.activeElement,get('[name=approvedBy]'));
    for (const name of ['approvedBy','justification','evidence']) get('[name='+name+']').value = 'Example';
    get('[name=expiresAt]').value = '2099-12-31T12:00';
    button(finish).focus();
    button(finish).click();
    await wait(() => !get('[name=approvedBy]'));
    assert.equal(doc.activeElement,button(finish === 'Cancel' ? 'Accept risk' : 'Replace decision'));
  }
  assert.equal(get('.shell-toast[role=status]').textContent,'Decision recorded');
});
