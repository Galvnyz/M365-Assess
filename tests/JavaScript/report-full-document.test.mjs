// Export → Full PDF report: the whole assessment as one document to read from front to back.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {candidate, fixture} from './parity/candidate.mjs';

// Opens Export and takes the document at the moment it is sent to the printer.
async function print(t, data, overrides = null) {
  const page = await candidate(t, data, '', overrides);
  const {doc, get, wait} = page;
  let printed;
  const append = doc.body.append.bind(doc.body);
  doc.body.append = (...nodes) => {
    append(...nodes);
    for (const frame of nodes) if (frame.tagName === 'IFRAME') frame.contentWindow.print = () => { printed = {name:doc.title, doc:frame.contentDocument}; };
  };
  get('.shell-tools > .primary').click();
  await wait(() => get('.delivery'));
  get('[aria-label="Print / PDF · Full PDF report"]').click();
  await wait(() => printed);
  const all = selector => [...printed.doc.querySelectorAll(selector)];
  const texts = selector => all(selector).map(el => el.textContent);
  // A check starts with its number.
  const article = name => all('article').find(el => el.querySelector('h4').textContent.replace(/^[\d.]+ /,'') === name);
  return {...page, ...printed, body:printed.doc.body.textContent, all, texts, article};
}

test('The full PDF report has every check once, with what was found, the fix and the evidence', async t => {
  const data = fixture();
  Object.assign(data.findings[0],{rationale:'Because of <b>this</b>.', evidence:{raw:JSON.stringify({checked:2, accounts:[
    {upn:'ana@example.test', methods:['Text message','Phone call']},{upn:'ben@example.test', methods:[]}]})}});
  const {ReportModel, name, all, texts, article, body} = await print(t,data);
  const model = ReportModel.create(data);
  assert.match(name,/^[^-].*-Full-Report-2026-01-15$/);
  for (const row of [...model.findings,...model.indicators]) assert.equal(all('article[id="check-' + row.instanceId + '"]').length,1,row.checkId);
  const first = article(data.findings[0].setting);
  const parts = [...first.querySelectorAll('h5')].map(el => el.textContent);
  assert.deepEqual(parts.filter(part => /^(Why|How|Evidence|Framework)/.test(part)),['Why it matters','How to fix it','Evidence','Framework controls']);
  assert.match(first.textContent,/What was foundWhat is recommended/);
  // Evidence of any shape becomes a table with readable headings, and markup stays text.
  assert.deepEqual([...first.querySelectorAll('.evidence table:last-child tbody tr')].map(tr => [...tr.children].map(td => td.textContent)),
    [['ana@example.test','Text message, Phone call'],['ben@example.test','—']]);
  assert.match(first.textContent,/Because of <b>this<\/b>\./);
  assert.ok(first.textContent.indexOf('Because of') < first.textContent.indexOf('How to fix it'));
  assert.equal(all('script, article b b').length,0);
  assert.deepEqual(texts('h2').slice(0,3).map(title => title.replace(/^\d+ /,'')),['Contents','How to read this report','Results at a glance']);
  assert.match(body,/If something is not clear/);
});

test('Every number in the full PDF report leads to a heading with that number', async t => {
  const {doc, all} = await print(t,fixture());
  const links = all('a[href^="#"]');
  assert.ok(links.length > 20);
  for (const link of links) {
    const target = doc.getElementById(link.getAttribute('href').slice(1));
    assert.ok(target,link.outerHTML);
    const heading = /^H\d$/.test(target.tagName) ? target : target.querySelector('h4');
    const number = link.closest('nav') ? link.querySelector('b').textContent : link.closest('td.see') && link.textContent;
    if (number) assert.ok(heading.textContent.startsWith(number + ' '),number + ' leads to ' + heading.textContent);
  }
  // The top of the page names the chapter, so a reader can find a number while turning pages.
  const css = all('style').map(el => el.textContent).join('');
  for (const section of all('section')) assert.ok(css.includes('@page ' + section.style.getPropertyValue('page') + '{@top-right{content:'));
});

test('The full PDF report cuts very long lists and says so', async t => {
  const data = fixture();
  data.findings[0].evidence = {raw:JSON.stringify({accounts:Array.from({length:130},(_,i) => ({upn:'person' + i + '@example.test', state:'enabled'}))})};
  const {article} = await print(t,data);
  const {textContent:text} = article(data.findings[0].setting);
  assert.match(text,/Accounts · 130/);
  assert.match(text,/person99@/);
  assert.doesNotMatch(text,/person100@/);
  assert.match(text,/30 more left out here\. The interactive report has all of them\./);
});

test('The full PDF report leaves out what the assessor hid, and owners, tickets and notes', async t => {
  const data = fixture();
  const {ReportModel} = await candidate(t,data);
  const [row, other] = ReportModel.create(data).findings;
  const {body, texts, article} = await print(t,data,{hiddenFindings:[row.instanceId], hiddenElements:['roadmap-lane-later','appendix-ca-policies'],
    planning:{schemaVersion:'1.0', items:{[other.instanceId]:{owner:'OWNER-SENTINEL', ticket:'TICKET-SENTINEL', notes:'NOTE-SENTINEL'}}}});
  assert.equal(article(row.setting),undefined);
  assert.match(body,/1 check left out by the assessor\. The totals still count it\./);
  assert.doesNotMatch(body,/SENTINEL/);
  assert.equal(texts('h3').some(title => /Later · /.test(title)),false);
  assert.equal(texts('h2').some(title => /Conditional Access policies/.test(title)),false);
});

test('The full PDF report explains only the words that it uses, and never calls a gap a pass', async t => {
  const data = fixture();
  data.findings[0].rationale = 'A break-glass account needs MFA.';
  const {texts, body} = await print(t,data);
  const words = texts('section:has(h2) td:first-child');
  assert.ok(words.includes('Emergency access account'));
  assert.ok(words.includes('MFA (multifactor authentication)'));
  assert.ok(!words.includes('MTA-STS'));
  assert.match(body,/A missing result is not a pass\./);
  const empty = await print(t,{...fixture(), findings:[], indicators:[], assessmentDecisions:null});
  assert.match(empty.body,/This run recorded no configuration checks\./);
  assert.equal(empty.texts('h2').some(title => /Every check|Index of checks|Action plan/.test(title)),false);
});

test('The full PDF report of a redacted copy says that names are left out and has no tenant chapter', async t => {
  const {all, texts} = await print(t,{...fixture(), redacted:{names:0, decisions:0}});
  assert.match(all('.cover')[0].textContent,/left out of this copy/);
  assert.equal(texts('h2').some(title => /Your tenant|Conditional Access policies|Outside access|Changes since/.test(title)),false);
});

test('The full PDF report shows a logo only in a white label report', async t => {
  const tenantLogo = 'data:image/png;base64,iVBORw0KGgo=';
  assert.equal((await print(t,{...fixture(), tenantLogo})).all('.cover img').length,0);
  assert.equal((await print(t,{...fixture(), tenantLogo, whiteLabel:true})).all('.cover img')[0].getAttribute('src'),tenantLogo);
});
