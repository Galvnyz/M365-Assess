// X01–X03 and A04–A06. Called only with the report and CSV from the trusted
// local fixture. Nothing is read from an assessment supplied by the caller.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {execFileSync} from 'node:child_process';

export async function decisionJourney(page, url, temp, checks) {
  await page.setViewportSize({width:390,height:850});
  const now = Date.now();
  const day = 86400000;
  await page.clock.install({time:new Date(now)});
  await page.goto(url + '#explore');
  const button = name => page.getByRole('button',{name,exact:true});
  const activate = locator => locator.press('Enter');
  const search = page.getByRole('searchbox',{name:'Filter findings'});
  await search.fill('ENTRA');
  await page.locator('#ex-current-match').waitFor();
  await search.press('ArrowDown');
  const selected = await page.locator('tr[aria-current=true] td[data-col=finding] .shell-link').innerText();
  await search.press('Enter');
  assert.equal(await page.locator('dialog h2').first().innerText(),selected);
  await page.keyboard.press('Escape');
  await page.locator('dialog').waitFor({state:'hidden'});
  assert.ok(await search.evaluate(el=>el===document.activeElement),'Focus back on Explore search');
  assert.equal(await search.inputValue(),'ENTRA');

  const navigate = async name => {
    await page.keyboard.press('/');
    const query = page.getByRole('searchbox',{name:'Search the report'});
    await query.fill(name);
    await query.press('Enter');
    await query.waitFor({state:'hidden'});
  };
  const decision = async (check, action) => {
    await search.fill(check);
    await page.locator('.ex-results tbody tr:only-child').waitFor();
    await search.press('Enter');
    await activate(button('Plan or record decision'));
    await activate(button(action));
    await page.locator('[name=approvedBy]').fill('Synthetic reviewer');
    await page.locator('[name=justification]').fill('Fixture validation');
    await page.locator('[name=evidence]').fill('Fixture record');
    const time = ms => new Date(ms).toISOString().slice(0,19);
    await page.locator('[name=approvedAt]').fill(time(now-day));
    await page.locator('[name=expiresAt]').fill(time(now+day));
    await activate(button('Record decision'));
    await button('Renew decision').waitFor(); // It expires tomorrow.
    assert.match(await page.locator('.plan-editor').innerText(),/Expires soon/);
  };

  await decision('ENTRA-ADMIN-004.1','Accept risk');
  await navigate('Findings');
  await decision('CA-FIXTURE-001.1','Manual attestation');
  await navigate('Briefing');
  await page.locator('.brief-home').waitFor();
  // Decisions clear the configuration work. The flagged indicator still needs a person.
  assert.equal(await page.locator('.brief-priority').count(),2);
  assert.match(await page.locator('.brief-priority').first().innerText(),/Potential signs of compromise/);
  assert.match(await page.locator('.brief-priority').last().innerText(),/Internal app grants/);
  await navigate('Actions');
  await activate(button('Decisions (2) · 2 expire soon'));
  const [download] = await Promise.all([page.waitForEvent('download'),activate(button('Download decisions'))]);
  assert.equal(download.suggestedFilename(),'_Assessment-Decisions.json');
  const dir = path.join(temp,'decisions');
  fs.mkdirSync(dir);
  await download.saveAs(path.join(dir,download.suggestedFilename()));
  fs.writeFileSync(path.join(dir,'checks.csv'),checks);
  execFileSync('pwsh',['-NoProfile','-File','tests/Browser/Assert-DecisionRoundTrip.ps1','-CaseDirectory',dir],
    {stdio:'inherit'});

  // Let both expiries fire without navigating or triggering another edit.
  await page.clock.fastForward(2*day);
  const expired = page.locator('main .plan-form summary').filter({hasText:'Expired'});
  await expired.nth(1).waitFor();
  await activate(expired.first());
  page.once('dialog', dialog=>dialog.accept());
  await activate(button('Remove decision'));
  await button('Decisions (1)').waitFor();
  await navigate('Briefing');
  await page.locator('.brief-priority').first().waitFor();
  assert.match(await page.locator('.brief-priority').first().innerText(),/Admin MFA Method Strength/);
}
