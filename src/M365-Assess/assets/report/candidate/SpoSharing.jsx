// https://learn.microsoft.com/en-us/sharepoint/external-sharing-overview
// https://learn.microsoft.com/en-us/sharepoint/shareable-links-anyone-specific-people-organization
// https://learn.microsoft.com/en-us/sharepoint/change-external-sharing-site
const SpoSharing = (() => {
  const limits = 'The more restrictive of the organization and site settings limits external sharing. The default link choice does not establish who has access.';
  const guidance = 'Anyone links can be forwarded and opened without signing in. Organization links work for signed-in members and Microsoft 365 can redeem them automatically for recipients. Creating either kind of link alone does not make an item searchable for everyone or prove that Copilot returned it. Check separate grants and inherited permissions.';
  // Ordered by audience, never by the underlying enum number.
  const levels = [
    ['Only people in your organization','disabled','disabled (no external sharing)'],
    ['Existing guests','existingExternalUserSharingOnly','existing external users only','existing guests only'],
    ['New and existing guests','externalUserSharingOnly','external users only (require sign-in)'],
    ['Anyone','externalUserAndGuestSharing','external users and guests (anyone with link)'],
  ];
  const key = value => String(value ?? '').trim().toLowerCase();
  const rank = value => levels.findIndex(names => names.some(n => key(n) === key(value)));
  function site(config, configured, link) {
    const organization = config?.SharingLevel;
    const tenantRank = rank(organization), siteRank = rank(configured);
    const type = key(link);
    return {
      organization:levels[tenantRank]?.[0] || organization || 'Unknown',
      configured:levels[siteRank]?.[0] || configured || 'Unknown',
      effective:levels[Math.min(tenantRank,siteRank)]?.[0] || 'Unknown',
      defaultLink:['none','inherit'].includes(type)
        ? config?.DefaultLinkType ? config.DefaultLinkType+' (organization default)' : 'Unknown'
        : link || 'Unknown',
    };
  }
  function link(scope, policy, {expired,revoked,directGrant} = {}) {
    const audience = key(scope);
    let detail = 'Verify the link audience and permissions.';
    if (revoked === true) detail = 'The link was revoked.';
    else if (expired === true) detail = 'The link has expired.';
    else if (['anonymous','anyone'].includes(audience)) {
      const limit = rank(policy?.effective);
      detail = limit >= 0 && limit < 3
        ? 'Anyone links are blocked under the current limits. A suspended link may work again if sharing resumes. Check expiry and revocation before relaxing limits.'
        : 'Anyone receiving an active link can open it without signing in. Check whether the link is still usable.';
    } else if (audience === 'organization') detail = 'A signed-in member can redeem the link. Microsoft 365 may do this automatically for a recipient. Guests cannot use this link.';
    else if (audience === 'users') detail = 'Only named recipients can use this link after authentication.';
    else if (audience === 'existingaccess') detail = 'This link provides no additional access.';
    return detail + (directGrant === true ? ' Removing the link leaves the separate direct grant in place.' : '');
  }
  return {site,link,limits,guidance};
})();
