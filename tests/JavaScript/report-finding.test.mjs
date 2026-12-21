import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

const check = '#check/ENTRA-ADMIN-004.1';
const learn = 'https://learn.microsoft.com/en-us/entra/';
const sample = () => {
  const data = fixture();
  data.assessmentDecisions = null;
  const row = data.findings[0];
  row.references = [
    {url:'http://example.test'}, {url:'https:relative'}, {url:'https://'}, {url:'javascript:void(0)'},
    {url:learn, title:'Learn how'}, null
  ];
  row.fwMeta['nist-800-53'].controlId = ['AC-2','AC-2(1)'];
  row.fwMeta['extra-framework'] = {controlId:'SA-1; SA-2'};
  row.remediation = 'Portal > Policies > \x60Sharing\x60. Run: Get-Example -Identity test@example.test | Select-Object $_.Url. Confirm 1.2.3.\n' +
    '\x60\x60\x60Get-Item <path>\x60\x60\x60\nRun: Get-Example -Version 2.1';
  return data;
};

test('X04 X05 Markdown includes risk, effective sequence and every linked control while the ticket stays plain', async t => {
  const data = sample();
  const row = data.findings[0];
  row.impact = 'Specific impact';
  row.rationale = 'Specific reason';
  row.intentDesign = true;
  row.intentRationale = 'Deliberate exception';
  const {get,win,button,wait} = await candidate(t,data,check,{roadmapOverrides:{'gf-1':'soon'}});
  await wait(() => get('.ex-guidance'));
  const copied = [];
  Object.defineProperty(win.navigator,'clipboard',{value:{writeText:async text => copied.push(text)}});
  button('Copy summary').click();
  button('Copy ticket').click();
  await wait(() => copied.length === 2);
  const [md, ticket] = copied;
  assert.match(md,/^\*\*\[Fail\]\*\* Admin MFA Method Strength \(ENTRA-ADMIN-004\.1\)/);
  assert.match(md,/Entra ID · Critical · Do Next/);
  assert.match(md,/Frameworks: cis-m365-v6 1\.2\.3 · nist-800-53 AC-2, AC-2\(1\) · extra-framework SA-1, SA-2/);
  assert.match(md,/Risk: Specific impact\nRationale: Specific reason\nConfigured by design: Deliberate exception/);
  assert.ok(md.includes('Current: ' + row.current));
  assert.ok(md.includes('Recommended: ' + row.recommended));
  assert.ok(md.includes('Reference: ' + learn));
  assert.doesNotMatch(md,/general guidance|http:|https:relative|javascript:/);
  assert.equal(ticket,[row.checkId+' · '+row.setting,'Fail · critical','Observed: '+row.current,
    'Expected: '+row.recommended,row.remediation,learn].join('\n'));
});

test('Passed and unknown checks keep configuration steps as background while failures lead with evidence', async t => {
  for (const status of ['Pass','Unknown','Fail','Review']) {
    const data = sample();
    Object.assign(data.findings[0], {status, impact:'Impact text', rationale:'Background text'});
    const {get,doc}=await candidate(t,data,check);
    assert.equal(get('.ex-background').open,false);
    assert.match(get('.ex-background').textContent,/Background text/);
    assert.equal(get('.ex-detail dt').textContent,'Current');
    assert.equal(get('.ex-guidance').closest('details') !== null,['Pass','Unknown'].includes(status));
    const headings = [...doc.querySelectorAll('.ex-detail > section > h3')].map(el=>el.textContent);
    if (status === 'Pass') assert.match(get('.ex-meaning').textContent,/passed/);
    if (status === 'Unknown') assert.match(get('.ex-meaning').textContent,/too little evidence/);
    if (status === 'Fail') assert.deepEqual(headings,['Why it matters','Recommended steps','References']);
    if (status === 'Review') assert.ok(headings.includes('What to verify'));
  }
});

test('X05 portal steps, inline, fenced and Run commands retain order and render as text', async t => {
  const {doc,get,wait} = await candidate(t,sample(),check);
  await wait(() => get('.ex-guidance'));
  const guide = get('.ex-guidance');
  assert.deepEqual([...guide.querySelectorAll('code')].map(c=>c.textContent),[
    'Sharing','Get-Example -Identity test@example.test | Select-Object $_.Url','Get-Item <path>','Get-Example -Version 2.1'
  ]);
  assert.equal(guide.querySelector('path'), null);
  assert.match(guide.textContent,/Portal > Policies > Sharing\./);
  assert.match(guide.textContent,/Confirm 1\.2\.3\./);
  assert.equal(guide.querySelectorAll('pre code').length,3);
  const refs = [...doc.querySelectorAll('.ex-detail a')];
  assert.equal(refs.length,1);
  assert.equal(refs[0].href,learn);
  assert.equal(refs[0].rel,'noopener noreferrer');
});

test('X04 X05 fallback guidance is labelled, blocked clipboard offers selected text and restores focus', async t => {
  const data = sample();
  data.findings[0].evidence = {observedValue:false,expectedValue:0};
  const {get,doc,win,button,wait} = await candidate(t,data,check);
  await wait(() => get('.ex-guidance'));
  assert.match(get('.ex-detail').textContent,/Risk \(general guidance\).*Global Admin accounts/);
  const copy = button('Copy summary');
  copy.focus();
  copy.click();
  await wait(() => get('textarea[aria-label="Text to copy"]'));
  const fallback = doc.activeElement;
  assert.equal(fallback.tagName,'TEXTAREA');
  assert.equal(fallback.selectionStart,0);
  assert.equal(fallback.selectionEnd,fallback.value.length);
  assert.match(fallback.value,/Risk \(general guidance\): Global Admin accounts/);
  assert.match(fallback.value,/Current: false\nRecommended: 0/);
  fallback.dispatchEvent(new win.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));
  await wait(() => doc.activeElement === copy);
  assert.equal(get('textarea[aria-label="Text to copy"]'),null);
});
