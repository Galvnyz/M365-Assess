import {strict as assert} from 'node:assert';
import fs from 'node:fs';
import test from 'node:test';

const root = 'src/M365-Assess/assets/report/';
const load = (file, name) => new Function(fs.readFileSync(root + file,'utf8') + '\nreturn ' + name)();
const why = load('04-Risk.jsx','whyItMatters');

test('Shared guidance distinguishes link creation, redemption and alternative access from policy limits', () => {
  const links = why({checkId:'SPO-SHARING-001.1'});
  assert.match(links,/redeem.*automatically/i);
  assert.match(links,/Copilot/);
  assert.doesNotMatch(links,/indexed|permanent/i);
  assert.match(why({checkId:'SPO-SITE-001'}),/more restrictive/i);
});

test('The narrower limit applies in either direction, independently of the link default', () => {
  const spo = load('candidate/SpoSharing.jsx','SpoSharing');
  const policy = spo.site({SharingLevel:'External users and guests (anyone with link)',DefaultLinkType:'Anyone'},'ExistingExternalUserSharingOnly','Specific people');
  assert.deepEqual(policy,{organization:'Anyone',configured:'Existing guests',effective:'Existing guests',defaultLink:'Specific people'});
  assert.equal(spo.site({SharingLevel:'ExternalUserSharingOnly'},'ExternalUserAndGuestSharing').effective,'New and existing guests');
  assert.equal(spo.site({SharingLevel:'Anyone',DefaultLinkType:'Anyone'},'disabled').defaultLink,'Unknown');
  assert.equal(spo.site({SharingLevel:'Anyone',DefaultLinkType:'Anyone'},'disabled','None').defaultLink,'Anyone (organization default)');
  for (const value of [null, 'Conflicting records', 'unknownFutureValue', 'Skipped']) {
    assert.equal(spo.site({SharingLevel:value},'Anyone').effective,'Unknown');
    assert.equal(spo.site({SharingLevel:'Disabled'},value).effective,'Unknown');
  }
});

test('A suspended Anyone link is distinct from an expired link, and a direct grant survives removing a link', () => {
  const spo = load('candidate/SpoSharing.jsx','SpoSharing');
  const policy = spo.site({SharingLevel:'Disabled (no external sharing)'},'ExternalUserAndGuestSharing');
  const suspended = spo.link('anonymous',policy,{directGrant:true});
  assert.match(suspended,/suspended/i);
  assert.match(suspended,/direct grant/i);
  assert.doesNotMatch(spo.link('anonymous',policy,{expired:true}),/suspended/i);
  assert.doesNotMatch(spo.link('anonymous',policy,{revoked:true}),/suspended/i);
  assert.doesNotMatch(spo.link('anonymous',spo.site(null,'Anyone')), /suspended/i);
  assert.match(spo.link('organization',policy),/automatically/);
  assert.match(spo.link('users',policy),/named recipients/);
  assert.match(spo.link('existingAccess',policy),/no additional access/);
});
