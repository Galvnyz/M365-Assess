# Changelog

All notable changes to M365 Assess are documented here. This project uses [Conventional Commits](https://www.conventionalcommits.org/).

## [Unreleased]

### Added

- **The Briefing says what Microsoft switches off soon, and what it affects here** (#1483). A new list, **Coming up**, shows two mail features that stop in 2027: sending mail with only a password, and Exchange Web Services. Each entry has the date, what stops, who or what is affected, what to do and Microsoft's announcement. It appears only when a check found something, or could not read it. The dates never change a score. The client summary has the dates and counts, and the full PDF report also has the names. The dates are in `controls/microsoft-deadlines.json`.
- **A check for Exchange Web Services** (#1481). `EXO-EWS-001` says whether EWS is off, limited to an allow list, or open to every app. **Coming up** names the apps on the list, or the apps that hold a permission for EWS, with their publisher and last sign-in. **Inventory → Enterprise apps** has a new column for the permissions that single users consented to.
- **A check for mailboxes that may send with only a password** (#1482). `EXO-SMTPAUTH-001` names the mailboxes that have SMTP AUTH turned on, also when it is off for the organization. `EXO-AUTH-002` still checks only the setting of the organization. A new file, `03b-SMTP-Sign-Ins.csv`, lists the accounts that signed in this way in the last 30 days and the addresses they sent from. It needs Microsoft Entra ID P1. Without it, the report says that the use is not known.
- **A page for AI agents** (#1484). **Tenant → AI agents** lists the agents that have their own identity in Entra ID, with what each can reach, who is responsible, its blueprint, its last sign-in and whether it is turned on. Tiles count the agents without a responsible person, with high access, with a blueprint from another organization, and the new ones. The full PDF report has a chapter about them. It needs no new permission, and the page stays away in a tenant without agents.
- **Two checks for new risk signals in Conditional Access.** Both say when a policy is report-only or leaves someone out, and both are **Not licensed** when the tenant can't use the condition.
  - `CA-AGENTRISK-001` (#1485) looks for a policy that blocks AI agents with high risk, which CISA requires in MS.AAD.9.1. It needs Entra ID P2 with Agent 365, or Microsoft 365 E7, and does not apply to GCC High and DoD.
  - `CA-INSIDERRISK-001` (#1214) looks for a policy that blocks users with elevated insider risk, a signal from Microsoft Purview. It needs Entra ID P2 and Insider Risk Management, which Microsoft 365 E5 includes.

### Changed

- **Mailbox access includes shared, room and equipment mailboxes** (#1488). The permission report read only user mailboxes, so access to the mailboxes that people really share was missing. `11c-Mailbox-Permissions.csv` has a new column `MailboxType`. The report counts shared mailboxes apart, because using them is normal: they matter only when the account has no MFA, is unused or was deleted. In the first comparison after the update, access to shared mailboxes is not called new. Collecting takes longer, because Exchange answers for one mailbox at a time.
- **Only a successful sign-in counts as use of an account** (#1486). Microsoft's last sign-in date also moves when a sign-in fails, so an unused account that someone tries to break into looked active. Stale admins, unused sync accounts, emergency accounts, the user summary, **Inventory → Users**, account review, seats to review and the exposures now use the last successful sign-in, interactive or not. The text of these checks and the details of an account name failed attempts since then, and **Users** has a column for them that you can turn on. Microsoft records successes since December 2023, so an older account without one says that instead of "Never signed in". `27-User-Inventory.csv` has a new column `LastAttemptDateTime`. The affected checks are marked in **Changes**.
- **Role assignments through PIM name the person behind them** (#1487). `IOC-ROLEADD-001` showed "MS-PIM" as the actor when a role was given through Privileged Identity Management, listed activations as new members, and could miss an assignment that only PIM logs. Each assignment is now one row that says who asked for it, and whether it is permanent, temporary, eligible or made outside PIM.
- **Conditional Access checks read the insider risk condition.** A policy that blocks only users with elevated insider risk was reported as a block for everyone that can lock out administrators, and one that asks them for MFA counted as MFA for all users.
- **Policies for guests, workload identities or AI agents no longer count as policies without a target** (`CA-FALLBACK-001`).
- **SharePoint's own permission names count as strong access** (#1497). An app can hold `AllSites.FullControl` from SharePoint itself, which gives the same access as `Sites.FullControl.All` from Microsoft Graph. `ENTRA-ENTAPP-004`, `IOC-CONSENT-001` and the report's permission colors knew only the Graph name. `ENTRA-ENTAPP-004` now also reports the Graph permissions that change every SharePoint site.
- **Missing modules are installed in a tested version.** When the assessment offers to install a module, it takes the version that the tests use, or a release with the same major version, instead of the newest one. The command it shows names the version too.
- **The full PDF report has clean bookmarks** (#1498). On Windows, each chapter title appeared twice. A check whose recorded lists are all empty no longer gets an "Evidence" heading with nothing under it.
- **Tenants with more than 10,000 apps get their app inventory and app checks.** Microsoft Graph returns 100 apps per page, and the assessment stopped at 100 pages.
- **`IOC-CONSENT-001` no longer takes `Mail.ReadBasic` for `Mail.Read`.** The basic permission does not open the text of a message.
- **`SECURITY.md` says which versions get fixes and what setup changes in a tenant** (#1489). It named version 1.x as supported and said that the tool never asks for a permission that can write, but the setup commands do.

## [3.5.0] - 2026-12-31

The report now shows what really changed in the tenant between two runs, brings open Defender alerts to the Briefing, and names paid seats and features that are not in use. Some checks give another result for the same tenant, and **Changes** marks those. The alert checks need `SecurityAlert.Read.All`: run `Grant-M365AssessConsent` again if your app registration does not have it.

### Added

- **Changes says who and what is new** (#1461). It compared only check results, so a new admin or a new forward to an outside address did not show. **Changes** now starts with the accounts, admin roles, apps, mailbox access, forwarding, connectors, partner organizations and devices that were added, changed or removed since the baseline, most important first. A list that was not read in full in both runs is not compared, and the page says so. Values that move every day, such as the last sign-in, are left out. Baselines hold these lists from this version on, so the first comparison after the update has none.
- **Open Defender alerts are findings** (#1462). `DEFENDER-ALERTS-001` fails when an alert of high severity from the last 90 days waits for someone, and `DEFENDER-ALERTS-002` warns about medium ones. Each names the alert, its age and status, the account and the device. Open high alerts always show on the **Briefing**. The checks need `SecurityAlert.Read.All`, which the SOC 2 section already used: run `Grant-M365AssessConsent` again if your app registration does not have it. Without it they are Unknown.
- **The report says why devices are not compliant** (#1463). It counted the devices and left out the cause. The compliance exposure in the Briefing now names the settings that fail most, is high when three in four devices fail, and says when Defender for Endpoint sees more devices than Intune manages. **Value Opportunity** no longer calls device management "In use" when most devices fail: it is **Partly set up**. The run writes the counts to `14b-Compliance-Settings.csv` and needs no new permission.
- **The report groups unread checks by the step they wait on** (#1465). When a service refuses the assessment, every check behind it had its own Unknown row, and the way to fix it was in each row. **Findings** and **Assessment → Collection** now say, for example, "8 checks wait on one step", with the command and the role that can run it. The end of the run says it too. Checks with another reason in common form a group as well. No result and no pass rate changes.
- **A setup command for Power BI** (#1464). `Grant-M365AssessFabricAccess` lets the assessment app read the Fabric tenant settings, which the Power BI checks need and which took several manual steps. A Fabric administrator runs it once. It changes one tenant setting, keeps the groups that are on it, shows the plan with `-WhatIf` and undoes itself with `-Remove`. See [Power BI and Fabric](docs/user/AUTHENTICATION.md#power-bi-and-fabric-one-time-setup).
- **Results show where Microsoft's Secure Score disagrees** (#1458). When Secure Score and a check look at the same setting and say something else, the finding now shows Microsoft's answer next to ours, and **Tenant → Secure Score** lists all of them. Differences with a known reason name it: for example, Secure Score calls mailbox auditing off in every tenant that was compared. 68 Secure Score items are matched to checks. It never changes a result.
- **The whole report as one PDF to read from front to back.** **Export → Full PDF report** is for people who prefer a long document over an interactive page. It opens with a contents list and a page on how to read it, then has the priorities, the action plan, every check with what was found, why it matters, how to fix it and the evidence, the tenant details, the results by framework, an explanation of the terms and an index. The checks are numbered, and the top of every page shows the part that you are in. The other PDFs keep their length.
- **The Excel workbook has a Value Opportunity sheet** (#1400). One row per licensed feature, with the same results as the report page. The sheet is left out when the section did not run.
- **Value Opportunity names the paid seats to review** (#1396). Per product: seats that are not assigned, seats of disabled accounts, seats of accounts with no sign-in for 90 days, and seats that another product of the same account already includes. Each number opens those accounts in **Inventory**. There are no prices, and free, trial and self-service products are left out.
- **Value Opportunity shows renewal dates and trials** (#1397). Every subscription is listed with the date on which it ends or renews. A feature that only a trial supplies says so in its row, because it stops when the trial does. It uses `Organization.Read.All`, which the section already had.
- **Value Opportunity shows how many people use each service and Copilot** (#1398). The number of users and active users of Exchange, Teams, SharePoint, OneDrive and Microsoft 365 Copilot, without names. It needs `Reports.Read.All`, which Inventory already used, and works in the global cloud only.
- **Value Opportunity covers 15 more paid features** (#1399). A tenant that pays for Microsoft 365 E5 and ignores these saw no gap before.
  - New results: Defender for Identity, Safe Documents, Endpoint DLP, Communication Compliance, Records Management, Audit (Premium), Privileged Access Management, Customer Key, Remote Help, Endpoint Privilege Management and Microsoft 365 Copilot.
  - Attack Simulation Training, Insider Risk Management, eDiscovery (Premium) and Windows Autopatch show as **Not verified**, with the place to look in the portal. The assessment does not read them.
  - The settings come from three small files of the Intune and Security sections, with counts only. No new permission is needed.
  - **Start here** shows the first six features. The others are in the table.
- **Choose the frameworks that apply** (#1468). With `-ApplicableFramework 'cis-m365-v7', 'cisa-scuba'`, open checks that belong only to other frameworks leave the Briefing, the summaries and the roadmap. They get a list of their own under **Findings → Actions**, and every export still lists or counts them. The pass rates do not change, so runs stay comparable. Critical checks and open Defender alerts always stay. Without the parameter the report is the same as before. See [Choose the frameworks that apply](docs/user/COMPLIANCE.md#choose-the-frameworks-that-apply).
- **The docs say why some SharePoint checks need an administrator** (#1466). Graph does not return these settings, and the app sign-in that could needs write access to every site. [Understanding your results](docs/user/UNDERSTANDING-RESULTS.md#sharepoint-settings-that-need-an-administrator) lists the checks and a command to look the settings up.

### Changed

- **Setting names stay the same when a section can't be read** (#1475). When `COMPLIANCE-LABELS-001`, `COMPLIANCE-LABELS-002` or `COMPLIANCE-ALERTPOLICY-001` could not be read, the result had another name than in a normal run, so Changes listed one check as removed and another as new. Saved decisions carry over.

### Fixed

- **SOC 2 evidence no longer shows the limit as the total** (#1462). For sign-ins, risk detections, alerts and role changes, 100 events could mean 100 or 10,000. It now says "100 or more".
- **Fix steps name the menus Microsoft uses today** (#1387). About 150 fix steps still led to menus that are gone, such as **Protection** in the Entra admin center and the old Security admin center. They now follow the paths in the check registry, and a test compares the two.
- **Partner groups count as admin role holders** (#1405). In a tenant managed by a partner, the admin role checks skipped the partner's groups (GDAP) and could say that nobody else holds a role. The checks for administrators, inactive and synced admins, role groups and the SOC 2 controls now name them, and ask for a review of what can't be read from this tenant.
- **Four checks no longer pass without proof** (#1409):
  - `DEFENDER-PRIORITY-001` and `-002` need a preset security policy that is turned on, and say who it covers.
  - `DEFENDER-VULNSCAN-001` passes only when Defender Vulnerability Management returned device results.
  - `EXO-LOCKBOX-001` reads the license from the service plan, so it finds Customer Lockbox in every product that includes it.
- **An Intune policy for a platform nobody uses is not a failure** (#1469). A missing Windows, iOS or Android policy failed although no such device was enrolled. These checks are now Not applicable and say so. When the device list can't be read, they fail as before.
- **Owner checks of large SharePoint sites are no longer skipped** (#1403). In an automatic review, reading the files of a batch could use up its whole time, and the owner and group checks after it stopped at once. They now have a budget of their own. A manual selection keeps one limit for everything.
- **More app permissions are recognized as dangerous** (#1411). Apps that can read or change every mailbox through `MailboxItem.*`, every Teams chat, channel, meeting transcript, OneNote notebook or Copilot conversation now show it in the report, and `ENTRA-ENTAPP-008` and `ENTRA-ENTAPP-011` count them.
- **An app's admin role no longer hides that it could take over the tenant** (#1410). The row names both.
- **Personal mail services are the same everywhere** (#1412). **Outside access** and the forwarding checks used two lists. They now share one.
- **SharePoint permission changes count only changes** (#1416). The link in the report counted every compared path, also the ones that stayed the same.
- **Shortened name lists don't show up as changes after the update** (#1474). Since v3.4.0 some checks sort their names before they show the first few, so the first comparison with an older run listed other names for the same accounts.
- **Print / PDF opens faster for a large tenant.** The browser laid the document out in a very narrow frame first. For about 600 checks, that step now takes less than a second instead of four.
- **The compliance workbook counts its pass rates one way** (#1414). The **Grouped by Profile** and **Combined** rows also divided by checks without a verdict, such as Review, so they showed a lower rate than the row above them.
- **A refused Graph request says so** (#1465). The reason of an Unknown check could hold only the request address, without the HTTP status. Such checks now name the status, so they are grouped under the step that grants the permission.
- **`-Comprehensive -FailOn` works without the ActiveDirectory module** (#1472). The run turned on the on-premises checks, could not load the module and always ended with exit code 1. It now leaves that section out and says how to add it.

## [3.4.0] - 2026-12-28

Many checks read their settings more accurately, so expect different findings than in earlier reports for the same tenant. **Changes** marks the ones that come from the update. Before you update a pipeline, read the entries on `-FailOn` (#1428), severity ratings (#1455) and module installs (#1435) below.

### Added

- **Secure Score page** (#1457). **Tenant → Secure Score** lists what Microsoft measures on your devices, from Defender for Endpoint, and in on-premises Active Directory, from Defender for Identity: the points you can still gain, how many devices are exposed and a link to each item. The run already collected these items, but no page showed them. They are Microsoft's measurement and don't count in the findings or pass rates. Details points to them when Active Directory itself was not collected, instead of showing 0 findings (#1404).
- **Changes says when a difference comes from the tool** (#1459). After an update, checks that work differently showed as Regressed or Improved although nothing had changed in the tenant. They now say **Checked differently since v3.4.0**, and one line at the top names both versions. They don't count as regressions in `-FailOn Regression` either. The gate names the ones that no longer pass, so you can look at them once.
- **A fix says when another one has to come first** (#1467). Turning off per-user MFA is unsafe until a Conditional Access policy requires MFA for all users. While that policy is missing, the fix for `ENTRA-PERUSER-001` opens with "Do this second" and links the first one, and the roadmap never lists it earlier. The workbook, the remediation export and the data for M365-Remediate say the same.

### Fixed

Many of these checks passed when they should not have, and some failed when nothing was wrong.

- **App checks see secrets and owners on the app registration** (#1423). `ENTRA-ENTAPP-001`, `-002`, `-012`, `-014`, `-015` and `-018` read only the enterprise app, but most secrets sit on the app registration. They now combine both. `-016` and `-017` also report owners of the app registration, who can add a secret and sign in as the app. When one of the two can't be read, a clean result is Unknown.
- **Conditional Access checks look at what a policy enforces** (#1424), following CIS Microsoft 365 v6.0.1:
  - `CA-MFA-ADMIN-001`, `CA-SIGNIN-FREQ-001` and `CA-PHISHRES-001` need all 15 administrator roles that CIS names. They name the missing roles, and fail when Global Administrator is one of them. Microsoft's policy template for administrators leaves out Global Reader, so tenants that use it no longer pass on it alone. A policy for all users now counts for all three, and exclusions ask for a review.
  - `CA-SIGNIN-FREQ-001` needs 4 hours or less, or every time. Any length used to pass.
  - `CA-PHISHRES-001` needs an authentication strength that allows only phishing-resistant methods. Any strength used to pass, ordinary MFA included.
  - `CA-USERRISK-001` and `CA-SIGNINRISK-001` need a policy that acts on high risk. User risk needs a password change or a block, and sign-in risk needs medium risk covered too.
  - `CA-INTUNE-001` and `CA-SIGNIN-FREQ-002` don't count a policy that acts only on risky sign-ins, and ask for a review when some users, apps or devices are left out.
  - `CA-DEVICE-001` and `CA-DEVICE-002` need a policy for all users that accepts nothing else, such as MFA, instead of a managed device.
- **More Conditional Access policies are read as they work** (#1425, #1450). `CA-DEVICECODE-001` finds a policy that blocks device code flow together with another flow. `CA-INTUNE-001` accepts "every time" for Intune enrollment. `CA-LEGACYAUTH-001` no longer counts a policy that only blocks device code flow, and `SPO-ACCESS-001` no longer passes on a policy that covers only old clients or only grants access.
- **Entra ID checks read what Microsoft returns** (#1437, #1444, #1445, #1446):
  - `ENTRA-SECDEFAULT-001` is Not applicable when Conditional Access is in use, because the two cannot be on together.
  - `ENTRA-SSPR-001` holds the MFA registration campaign and accepts the Microsoft-managed setting. `ENTRA-MFA-001` now shows how many member users can use MFA. Decisions on the campaign carry over.
  - `ENTRA-HYBRID-001` reads the date of the last password hash sync, which Microsoft returns only in Graph beta. It used to report a working sync as missing.
  - `ENTRA-HYBRID-002` no longer asks you to remove the role that the directory sync account needs. A new result, **Directory Sync Accounts No Longer Used**, finds leftover sync accounts instead.
  - `ENTRA-PIM-001` names Global Administrators who are eligible and also hold the role permanently.
  - `ENTRA-CONSENT-001` and `ENTRA-CONSENT-003` ignore entries that only cover teams and chats a user owns, and `ENTRA-CONSENT-003` recognizes the verified publisher setting.
  - `ENTRA-DEVICE-001` and `ENTRA-PASSWORD-005` no longer give a result when the setting was not returned or does not apply.
- **Shorter lists where one line said the same thing many times** (#1453). `ENTRA-ENTAPP-004` has one line for each app and permission with the number of users, and `ENTRA-PASSWORD-001` has one result for all domains.
- **The Intune default compliance check reads the right setting** (#1426). `INTUNE-COMPLIANCE-001` read the number of days before a silent device loses compliance. It now reads whether devices without a compliance policy count as not compliant. The setting is renamed to **Devices Without a Compliance Policy Marked Not Compliant**, and saved decisions carry over.
- **DMARC records are read tag by tag** (#1427). `p=none; sp=reject` and `p=reject; pct=0` passed because the check searched the text for `reject`. Records in testing mode (`t=y`) and domains with more than one DMARC record no longer count as enforced. The email report and the DNS section use the same reading.
- **Domains without an MX record are named as such** (#1439, #1449). On Windows, `DNS-MX-001` said that they point to another mail service. It also accepts the Exchange Online host names of GCC High, DoD and domains with DNSSEC.
- **Mail checks read the setting they are named after:**
  - `EXO-DIRECTSEND-001` reads whether Direct Send is rejected (#1431). It only looked at inbound connectors, which do not show it. The fix warns about printers and apps that send mail this way.
  - `EXO-FORWARD-001` reads every remote domain, not only the default one (#1440). The setting is renamed to **Auto-Forward to External (Remote Domains)**, and saved decisions carry over.
  - `DEFENDER-ANTISPAM-002` sorts the allowed senders by risk (#1454): your own domains first, with a note when SPF or DMARC does not protect them, then free mail services, wildcards and IP addresses.
- **Fewer findings are rated High or Critical without a reason** (#1455). 27 checks have a new rating that says what is missing when they fail. For example, `ENTRA-AUTHMETHOD-003` (only the app name is missing from the sign-in prompt) goes from Critical to Low, and `ENTRA-PERUSER-001` from Critical to Medium. `CA-DEVICE-002` goes up from Info to Medium. `-QuickScan` and `-FailOn High` or `Critical` follow these ratings, so they cover fewer checks. A rating far from the upstream one now needs a written reason.
- **Secure Score items have their details** (#1456). In `17-Improvement-Actions.csv` the category, maximum points, user impact and threats were empty on every row. They are filled in now, with new columns for the title, cost, fix and link.
- **`-FailOn` says which checks could not be read** (#1428). A critical check that lost its permission left the pipeline green without a word. A check that passed in the previous baseline and can no longer be read now fails the gate with exit code 1. Other checks that could not be read are counted in the console and in `_Gate-Result.json`, and `-FailOn High, Unknown` fails on them too.
- **Redaction covers more** (#1429): SharePoint and initial domains of any tenant, GCC High and DoD included, the user name in a OneDrive address, addresses with an apostrophe or accent, and IDs and IP addresses next to an underscore. Code such as `[File]::AppendAllText` is no longer changed. The redacted evidence package reads each file again with separate patterns and leaves out a file that still names someone.
- **The remediation export and the evidence package hold the findings of every collector** (#1430). They read only files with `config` in the name, about half of them.
- **A run no longer uses the previous tenant's email domains** (#1432). When several tenants were assessed in one PowerShell session and Exchange Online could not be reached for the second, its DNS checks could show the first tenant's domains.
- **Unattended runs no longer install modules** (#1435). With `-NonInteractive`, missing optional modules were downloaded while the run held tenant credentials. The run now leaves out the checks that need them and says so. The pipeline templates install every module they need. Add `MicrosoftTeams` and `MicrosoftPowerBIMgmt` to your own pipeline if it relied on the automatic install.
- **Administrators left out of a policy through a group or a role are reported** (#1438, `CA-EXCLUSION-001`). Only exclusions by name were seen. `INTUNE-RBAC-001` is now Unknown instead of Pass when role assignments cannot be read.
- **`-SaveBaseline` records which sections were covered, and the wizard's device code choice is used** (#1442).
- **Changes leaves out entries that say nothing** (#1406, #1460). A day count that moved on ("540 days ago") or a new Secure Score alone no longer shows as a change. A finding from a log search whose events are now too old says **No longer in the log window** instead of Improved. The same names in another order are no longer a change.
- **Changes can tell which checks a new version added or removed.** Baselines were saved without the version of the check list, so those checks showed as New or Removed. With baselines saved from now on, they show as **Added to registry** or **Removed from registry**.
- **Compromise checks find more and repeat less** (#1441, #1448):
  - `IOC-INBOXRULE-001` looks up recipients that Exchange lists as directory entries. A rule that forwards to a mail contact with an outside address was not reported. A recipient that is no longer in the directory gives a warning.
  - `IOC-INBOXRULE-002` also reads rules that soft-delete mail.
  - `IOC-MFAMETHOD-001` no longer lists methods and app passwords that an administrator removed.
  - `IOC-CONSENT-001` names the application instead of the API and an ID. The same grant made again and again is one line with a count and the first and last date.
  - Forwards say when the outside domain belongs to a partner that administers the tenant.
- **Defender checks look at the setting instead of a sign of it** (#1433, #1436, #1447):
  - `DEFENDER-ZAP-001` reads the Teams protection policy, and is Not licensed without Defender for Office 365.
  - `DEFENDER-CFGDETECT-001` looks for device checks in the tenant's Secure Score. It failed in every run, because Microsoft's catalog does not have the values it looked for.
  - `DEFENDER-REALTIMESCAN-001` passes only when an assigned Intune policy turns real-time protection on. A policy name with "antivirus" in it used to be enough.
  - `DEFENDER-MALWARE-002` fails when the attachment filter is off, and Safe Links policies must cover links in email.
  - Malware policies managed by a preset count under `DEFENDER-ANTIMALWARE-001`, so they have framework mappings.
- **The Teams lobby check fails when trusted outside organizations skip the lobby** (#1434). `TEAMS-MEETING-003` accepted that setting.
- **Results instead of a review where Microsoft returns a plain value** (#1451): `EXO-ADDINS-001`, `EXO-SHARING-001`, `ENTRA-GUEST-002` and `SPO-LOOP-002`.
- **No warning about a permission that commercial tenants do not need** (#1452). `Exchange.ManageAsApp` on Microsoft Exchange Online Protection is for GCC High and DoD only. Setup and the check at the start of a run no longer ask for it elsewhere. An app that has it keeps working, and you can remove it.

## [3.3.1] - 2026-12-25

Two security fixes: the Power BI collector no longer writes a client secret to disk, and setup gives new apps only read-only Entra roles.

### Security

- **The client secret is no longer written to disk for the Power BI collector.** With `-ClientId` and `-ClientSecret`, the Power BI collector's child process got the secret through a temporary script file. A run deleted that file when it finished, but it stayed behind if the run was killed. A secret or output folder with a single quote in it also broke the script, and part of the secret could end up in the assessment log. The secret now goes only to the child process, which clears it before signing in. Certificate sign-in was not affected.
- **Setup no longer assigns Compliance Administrator.** `Grant-M365AssessConsent` gave the assessment app this role unless `-LeastPrivilege` was used, although it can change DLP, retention and sensitivity label policies and the assessment only reads. Setup now assigns only Security Reader and Global Reader. New apps can report `COMPLIANCE-COMMS-001` (Communication Compliance) as Unknown; assign the role yourself if you need that check. In our lab test, a newly set up app also got Unknown for `BACKUP-ENABLED-001` (Microsoft 365 Backup), and the cause isn't confirmed. The Exchange role group Compliance Management is still added unless `-LeastPrivilege` is used.
- **Setup says when the app still holds that role.** An app set up earlier keeps Compliance Administrator, so its results do not change. To remove it, open **Entra ID > Roles and administrators > Compliance Administrator > Assignments**. Rerunning setup for the app warns, lists the role as `StillAssigned` and shows that path. It removes nothing itself.

## [3.3.0] - 2026-12-24

The report can now export a two-page summary to send to a client.

### Added

- **A short summary to send to a client.** **Export → Client summary** saves about two pages, as a PDF or an HTML file, for readers who find the full report a lot to take in. It has the same top priorities as the Briefing, each with what was found, why it matters and what to do, and ends with the next steps by timing. It follows your timing changes and hidden findings, and carries the logo and colors of a white label report. It names the company, but no accounts or observed values.

### Fixed

- **SMTP sign-in counts as sign-in protection in the Briefing.** `EXO-AUTH-002` ranked as a priority of its own, titled **SMTP AUTH Disabled (Org-Wide)**. That read as if it were already off, repeated advice from the sign-in priority, and could push potential signs of compromise off the list.
- **The Executive summary prints on one page** even when a run has many priorities and gaps in what was collected.
- **The Briefing says when it means interactive sign-ins.** A Global Administrator who "has not signed in for 200 days" could still have background sign-ins. It now reads "has not signed in interactively".

## [3.2.0] - 2026-12-23

The report now connects results across collectors: who outside has access, what one account reaches, which app permissions are dangerous, and which licensed features are in use. `-Comprehensive` collects everything in one run, and white label reports can carry your own logo and colors.

### Added

- **See who outside has access, and whether a former provider is gone** (#1321). **Inventory → Outside access** has one row per outside party with every way in the run found: guests, enterprise apps, partner groups, mail forwards and connectors, notification addresses, spam filter exceptions, cross-tenant settings and shared files. Each party shows its highest access, when it was first seen and when it was last used. Mark a party **Former** to get a removal list you can export. The Briefing names outside parties that can administer the tenant.
- **Dangerous app permissions stand out and explain themselves.** App permissions are colored and labelled by what they allow, from **Could take over the tenant** to **Can read anyone's mail or files**, in **Inventory → Enterprise apps**, **Outside access** and the app permission findings. Each dangerous one says in plain words what the app can do with it. **Outside access** and **Enterprise apps** show the reason in the row, so nothing has to be opened, and tell an app that holds an admin role today from one that could get it. An app that can read all mail or files no longer counts as limited access, an app that is turned off does, and SharePoint's `User.ReadWrite.All` is no longer taken for the Graph permission of the same name.
- **See what one account reaches** (#1322). Accounts in **Inventory → Users** carry tags such as **Global Admin**, **Password only** and **Opens 4 mailboxes**. The account's details list its roles, the mailboxes it can open or send from, its groups, teams and devices, whether on-premises Active Directory controls it and how it signs in.
- **New check for mail forwarded to personal mail services** (#1327): `EXO-PERSONALMAIL-001` fails when a mailbox forward or mail flow rule sends mail to a service such as Gmail or Outlook.com. The compromise checks now also say whether a forward goes to personal mail, to a domain that guests or connectors use, or to a domain not seen among them.
- **The Briefing joins more facts into exposures** (#1320, #1323, #1324, #1325): accounts that can open many mailboxes or that have mailbox access without MFA, mailing lists open to anyone, devices assigned to unused or administrator accounts, forwards to personal mail, inbox rules that send mail outside, and administrators whose only MFA method is a text message or phone call. **Inventory → Mailbox access** lists every grant.
- **New check for mailing lists open to outside senders** (#1323): `EXO-GROUPSENDER-001` finds distribution lists, including dynamic ones, that accept mail from anyone. It fails for all-staff lists and lists with 50 or more members, and warns for smaller ones. Lists that restrict senders are left out, and lists that hold outside mail for approval are counted apart.
- **New check for Windows devices without security updates** (#1325): `INTUNE-OSBUILD-001` compares each managed Windows device with Microsoft's end of servicing dates for its release and edition. It fails when a device is past the date, and warns when the date is less than 90 days away or the edition isn't known. The dates are in `controls/windows-servicing.json`.
- **Enterprise app inventory** (#1319): `06b-Enterprise-Apps.csv` lists every enterprise app with its publisher's name, tenant and verified name, the date it was added, its first application permission, its highest permission tier, directory roles and last sign-in. It covers permissions on Microsoft Graph, Exchange Online and SharePoint Online. The report shows it on a new **Enterprise apps** tab in Inventory, and the app permission findings open exactly the apps they name.
- **New check for lockout risk** (#1326): `CA-LOCKOUT-001` looks at enabled policies that block all users from all apps, such as a policy that allows only certain countries. It fails when such a policy excludes no enabled account, and warns when none of the excluded accounts is recognised as emergency access.
- **See what left Microsoft 365, not only what could.** The Email section now lists the
  mail that Exchange delivered to outside forwards in the last 90 days, files that guests
  and anonymous link users opened or downloaded, files shared outside, eDiscovery exports,
  and when a forward was set and by which account. The report shows it under **Inventory →
  Outside activity** and brings what needs a decision into the Briefing, together with
  outside apps that can read all mail or files and signed in lately. Every activity says
  how much of its period was read. It adds about a minute to a run, needs no new
  permission or license, and is left out of `-QuickScan`.
- **Compromise checks say whether mail reached a forward.** Inbox rules, mailbox forwards
  and mail flow rules that point outside now show how many messages Exchange delivered or
  blocked there in the last 90 days. The Briefing shows the same counts for inbox rules.
- **See what missing licenses do to the pass rate.** When some checks need a license
  the tenant lacks, **Scope and scores** now also shows a pass rate that counts them
  as not passed, and how many points it is below the observed rate. The headline
  rate is unchanged.

- **Accepted risks and attestations are labelled on the finding.** The Findings page
  shows **Accepted risk** or **Attested** next to the status, and says why when a
  decision has expired or the result has changed since. The finding panel, the
  findings PDF and the CSV carry the same label, and a **Decision** filter lists
  them. Statuses and scores do not change.

- **See which licensed features are in use** (#1394, #1395). **Tenant → Value Opportunity**
  is back after the version 2 rewrite dropped it. It says whether 15 features that a
  license adds, such as Conditional Access, Safe Links and Customer Lockbox, are in use,
  partly set up, not in use or not verified, and what decided it. **Start here** lists
  the licensed ones that are not in use, with the lowest effort first. The page needs the
  Value Opportunity section, which `-Comprehensive` includes. The redacted copy keeps it.

- **A clearer Export window.** Each row now says what the file is for, what private
  details it contains and which formats it comes in. The executive summary and the
  findings can be saved as a PDF, unsaved changes are flagged, and the window names
  the file it downloaded. On the Findings page you can export the current filter or
  everything.

- **A notice when Microsoft 365 hides names in usage reports.** The SharePoint page now
  says at the top when the tenant's report privacy setting is on, what is missing
  because of it and how to turn it off. Older reports need a new run to show it.
- **Clearer expanded priorities on the Briefing.** An expanded row now has labelled
  sections: what to do, who is affected and why each account is listed, how we know,
  and the related checks. Links to accounts open Inventory with only those records
  and their last interactive sign-in, instead of the full source table.
- **Reports follow your light or dark setting.** A report now opens in the same light
  or dark mode as the viewer's system, instead of always dark. A theme picked under
  **Appearance and preferences** still wins, and so does one set with `-ReportTheme`.
  Reports made with `-ReportMode Legacy` still open dark.

- **"Not collected" instead of "Unknown".** When a check has no result because its
  data could not be read, the report and workbook now say **Not collected**, and
  the report shows the reason and the access needed. **Unknown** is left for checks
  whose data was read but did not settle the answer. CSV and JSON files, baselines
  and the assessment gate still record `Unknown`.

- **Brand colors in white label reports.** `-BrandColor '#0078D4', '#FFB900'` matches a
  `-WhiteLabel` report to a company's palette: the first color fills the header and
  is used for links, buttons and a light background tint, and the others form a band
  under the header.
  Text stays readable in light and dark, and the colors for Fail, Warning, Pass and
  Review do not change. It also works on `Export-AssessmentReport.ps1`.

- **Your own logo in white label reports.** `-LogoPath` takes an SVG, PNG or JPEG
  file and shows it in the header of a `-WhiteLabel` report, in place of the company
  name and the tenant's own logo. Use it on a run, or on `Export-AssessmentReport.ps1`
  to update the report of a finished run.

- **White label reports carry the assessed company's name and logo.** With
  `-WhiteLabel`, the report header shows the tenant's company name and its Entra
  company branding logo in place of "Assessment", and the repeated company name and
  report title below it are gone. The logo is embedded, so the file still opens
  offline. A tenant without a logo shows the name alone. Reports without
  `-WhiteLabel` keep the M365 Assess header.

- **How to use the report, inside the report.** Select **How to use** in the header
  for five steps to work through a first read, what each page is for and what each
  result status means. It lists the pages in your report and names what the others need.

- **Security areas and Domains show more at a glance.** On the Findings page, each
  card now has an icon, a status, a bar of results by outcome, key figures such as
  admins without MFA, and its top issue, which opens directly. The most urgent
  cards come first, and areas that were not collected are named instead of left out.

- **Parallel collection for app registration runs.** Runs that sign in with a
  certificate thumbprint, certificate file or client secret now read Graph,
  Exchange Online and Purview at the same time, using up to six extra sessions.
  Results, log order and report are the same as before. Add `-Sequential` to
  collect one item at a time.

- **The SharePoint review runs alongside the other collectors.** In app
  registration runs it now starts as soon as the site inventory is ready, instead
  of after every other section. These runs also show milestones with the elapsed
  time in the console. The log still lists every collector.
- **Skip SharePoint items that only inherit.** `-SharePointSkipInherited` reads
  permissions for libraries and for the folders and files that have their own,
  and counts the rest. It is on in `-Comprehensive` runs and off otherwise.
  Inherited entries are also marked **Inherited** now instead of **Unknown**.
- **A slow sign-in log no longer holds up parallel runs.** SOC 2 audit evidence is
  now collected first, in the background, and with an Exchange session, so its
  sharing and DLP events are included. The failed sign-in query is retried once
  instead of four times.

- **Intune policies compared with CIS device baselines (#1155, #1156).** The Intune
  section now checks your assigned policies against the CIS benchmarks for Windows 11,
  Microsoft Defender Antivirus, Microsoft Edge and Microsoft Office, 861
  recommendations in all. Each benchmark profile gets a score, and a new **Device
  baselines** tab under **Compliance** lists every recommendation with its current
  value and the policy that sets it. The Excel matrix has the same data on two new
  sheets. A setting that no policy configures is **Review**, because Group Policy or a
  script can still set it. No new permission is needed.
- **Exposures on the Briefing.** The report now reads results from several
  collectors together and states the risks that only appear in combination:
  accounts that can sign in with only a password, Global Administrators that are
  synced or unused, accounts exempt from the legacy sign-in block, mailboxes that
  forward outside the organization, and device compliance that no policy relies
  on. Each exposure opens to the facts behind it, the accounts involved, the one
  change that breaks the chain, and whether it is proven or likely. Needs a Full
  report, which embeds the source records.
- **Full per-user MFA list in the run.** `ENTRA-PERUSER-001` used to keep ten
  account names. Its evidence now holds every account with per-user MFA enabled or
  enforced, so the report can tell which accounts have no MFA requirement at all.

- **Comprehensive run mode.** `Invoke-M365Assessment -Comprehensive`, or **C** in
  the wizard, collects everything in one run: every section including Compromise,
  SharePoint permissions on every eligible site, a baseline with drift and trend,
  the evidence package and all OSCAL exports. Data it can't reach is reported as a
  gap and the run continues. Options you pass yourself still win, and `-DryRun`
  previews the scope.
- **What was collected, at a glance.** The report's Briefing now groups every
  section as collected, partly collected, not collected, not licensed or not in
  this run. **Details → Collection** lists what each section holds, what is
  missing and why. This replaces the "Collection incomplete" link in the header,
  which appeared on nearly every run without saying what was affected. On the
  Briefing, each section has its own tag, so names and counts are easy to tell apart.
- **Quick scans check SharePoint sharing.** `-QuickScan` now also checks folder
  permissions on the 10 sites with the strongest signs of oversharing, for at most
  about 20 seconds a site. Interactive sign-in may ask for `Sites.Read.All` and
  `Reports.Read.All`. Runs with `-FailOn` are unchanged, and
  `-SharePointReview:$false` turns the check off.
- **Accept a risk by result, not only by exact value.** An accepted risk used to come
  back whenever its value changed, even by one domain. When you record one, you can now
  keep it accepted while the result does not get worse. Such a risk must be renewed
  within 12 months, and the finding shows the value from then next to the value now.
  Exact matching stays the default. The decisions file is now version 1.1; 1.0 files
  still work, but earlier releases cannot read a 1.1 file.
- **A warning before an accepted risk expires, and no need to pass the file every run.**
  Decisions that expire within 30 days (`-DecisionWarningDays`) are named on screen and
  in the log, and marked **Expires soon** in the report. Runs with `-AutoBaseline` now
  carry over the decisions saved with the tenant's newest baseline and say so;
  `-SkipSavedDecisions` turns that off. The interactive wizard can also take a decisions
  file.
- **A redacted copy of the report for outside parties.** `Export-M365RedactedReport`
  writes a separate HTML file with results, scores, framework coverage and guidance, but
  without names, domains, IDs, observed values, source records, notes, accepted risks or
  history. It is built only from text that ships with the module, checked before it is
  saved, and marked as redacted on every page. Read it before you share it: it still shows
  which checks failed.

### Changed

- **Export names say what each file is.** The executive brief is now the **Executive
  summary**, and **Finalize** is now **Full report to share**. Downloads start with
  the company name and end with the assessment date, such as
  `Contoso-Findings-2026-12-22.csv`, except the summary, which carries no company name.
- **`full-report.html` in evidence packages.** The full report was packed as
  `executive-report.html`, which read like a summary. Update any script that opens
  the old name. The contents are unchanged.
- **More useful CSV files.** The findings CSV now includes the current value, the
  recommended value and how to fix each check. The action plan CSV (formerly
  roadmap) adds the owner, ticket and notes. New columns follow the existing ones.
- **Check data from CheckID v3.8.0.** The reference links of 121 checks go to current
  Microsoft Learn pages. Results also map to a new framework, the CIS Power Platform
  benchmark v1.0.1. Ten of its checks are not built yet, because the settings are
  stored inside each environment (#1384). The emergency access check now maps to CIS
  1.1.2 instead of 1.1.4.
- **Value Opportunity files have new columns** (#1393). `41-Feature-Adoption.csv` has
  **Result**, **Evidence**, **EvidenceChecks** and **EvidenceSource** in place of
  **AdoptionState**, **AdoptionScore**, **PassedChecks**, **TotalChecks** and
  **DepthMetric**. `40-License-Utilization.csv` has **LicenseStatus**, **Products** and
  **LicenseName** in place of **IsLicensed**. The files list 15 features and leave out
  13 settings of services that are always on. Report data is now version 1.2.
- **No repeated lists under Details.** The license and admin role lists are gone
  from **Details → Tenant overview** when the Inventory page shows them. Lightweight
  reports keep them until the original file is attached in Inventory. The policy
  list is gone too, since the **Conditional Access** page covers it.
- **A shorter report menu.** The nine entries are now five: **Briefing**, **Findings**,
  **Tenant**, **Compliance** and **Changes**. **Actions** is a tab on **Findings**.
  **Tenant** lists **Conditional Access**, **SharePoint**, **Inventory** and **Outside
  access**, or is that page itself when a run has only one of them. **Details** is the
  clipboard icon beside **Export**. Links to the old pages still work, and
  `#outside-access` now opens that tab directly.
- **Clearer Compliance page.** The page now has two tabs. **By framework** keeps
  the framework picker, pass rate, profiles and workbook together above one table
  of families or controls. **Compare frameworks** lists every framework at once:
  tick the ones you want and choose **Selected** to see only those. The **Manage
  comparison** panel is gone. Family codes now say what they are, such as
  **Section 5**, so they no longer read like counts.
- **Clearer account review filters.** The loose row of filter buttons on the
  Inventory page is gone. Every count now sits in one of three rows, **Last
  sign-in**, **Access** and **Clean-up**, with aligned tiles that filter the table.
  A **Needs review / All accounts** switch sits above the table, and counts whose
  source is missing say **Not loaded** instead of 0. The other Inventory tabs use
  the same tiles.
- **Resizable Inventory columns.** Drag a header's right edge in any Inventory
  table, or focus it and use the arrow keys. Widths are remembered per table, and
  **Columns → Reset column widths** restores the automatic layout.
- **One ranked list on the Briefing.** Configuration problems, exposures and
  potential signs of compromise are now grouped by topic and ranked together by
  severity, in place of a red compromise banner and a separate exposures section.
  Compromise results are described as potential signs to confirm. The list shows
  three groups, or up to five when more than three are critical, and **Also found**
  opens exposures, email authentication and potential signs that ranked lower.
  Email authentication no longer has a reserved second or third place and ranks
  by severity too. The downloadable executive summary names the same topics.
  **Top priority** and this list open the page. The check counts, pass rates and
  **What was collected** follow them. Selecting an open check count again closes
  its list, and **Back to chart** now names what it closes, such as **Close failed
  checks**.

### Fixed

- **More Microsoft services are recognised as Microsoft's own.** Apps from two more Microsoft tenants, such as PowerShell Gallery, and Microsoft Entra Domain Services no longer appear as outside apps in the enterprise app checks.
- **Mailbox access of deleted accounts is no longer hidden** (#1324). The mailbox permission report dropped every entry shown as a security ID, including deleted accounts whose access was never removed. It now keeps those, and leaves out deny entries.
- **Guests no longer count as accounts with only a password.** Another organization signs them in, so this tenant can't tell. The exposure says how many guests it left out.
- **Admin role list and separation of duties name every holder** (#1312): `04-Admin-Roles.csv` now lists service principals, groups and partner groups next to users, and says whether each role is active or eligible, what it is scoped to and which tenant a partner group belongs to. `ENTRA-SOD-001` counts people the same way as `ENTRA-ADMIN-001`, names each holder, and shows apps and partner groups separately, so its number no longer disagrees with the export.
- **Partner checks report the partner groups and their roles** (#1313): `ENTRA-GDAP-001` names each partner group, its tenant or domain and every role it holds. Legacy delegated admin access (AdminAgents and HelpdeskAgents groups) is called out: it fails with a Tier-0 role, warns otherwise, and `ENTRA-GDAP-002` warns that it never ends.
- **User risk and sign-in risk policy checks report how many accounts they cover** (#1316): `CA-USERRISK-001` and `CA-SIGNINRISK-001` passed as soon as a risk policy existed. They now resolve its users, groups, roles and exclusions, and warn with the number of covered accounts and the names of administrators left out. A policy that also waits for a location, an app or the other kind of risk is named but not counted, because it protects its accounts only some of the time. An excluded emergency access account is not a gap. If the accounts can't be read, the result is Unknown.
- **MFA figures no longer count Exchange health mailboxes and Bookings calendars** (#1318): both are enabled accounts that belong to nobody and can't register MFA. Health mailboxes are recognised by name. Bookings accounts need the mailbox inventory from the same run. The Users inventory shows them on their own System accounts tile. `28-Mailbox-Inventory.csv` gains the `UserPrincipalName` and `ObjectId` columns.
- **License results fit every kind of plan** (#1392, CheckID v3.9.0). Value Opportunity only knew the
  plan names of commercial E3 and E5, so it told tenants with Business Premium,
  frontline, education or government plans that they had no license for features they
  own. Expired and suspended subscriptions no longer count as licensed, here and in the
  license checks of every section.
- **A feature is "in use" because it is turned on, not because checks pass** (#1393).
  Defender for Endpoint counted as adopted when a Secure Score check passed, and MFA as
  unused when people had it without a policy. Conditional Access no longer waits for
  Identity Protection, which needs a higher license.
- **SOC 2 sharing and DLP counts are no longer capped at 100.** Evidence items E-05 and
  E-07 read only the first 100 audit events and reported that as the total. They now
  count every event in the window, and say "at least" when the log was not read in full.
- **Audit log reads no longer stop early or count an event twice.** The compromise check
  for switched-off auditing trusted the total Microsoft reports, which can be far too
  low, and could miss events. It now reads to the end of the log.
- **Expired app credentials are found on both objects.** `ENTRA-ENTAPP-013` read only
  the enterprise app, so it missed expired secrets on app registrations and disagreed
  with the App Registrations export. It now reads both, says which object holds the
  credential and when it expired, and leaves out Microsoft's own apps.
- **Evidence columns keep their data.** Structured evidence on app and identity checks
  was saved as `System.Object[]`, so the rows were lost in the CSV files, the report
  and the workbook. It is now saved as JSON. The administrator checks also record the
  accounts behind the result.
- **Synced administrators no longer pass as cloud-only.** `ENTRA-SYNCADMIN-001` could
  report "all admins are cloud-only" while `ENTRA-CLOUDADMIN-001` failed on synced
  Global Administrators in the same run. The first check read the sync state from a
  list that never contains it. Both now read it from the account, and both include
  administrators who hold the role through a group. An account that can't be read
  gives Not collected instead of a Pass.
- **Emergency access accounts are no longer guessed from one exclusion.**
  `ENTRA-BREAKGLASS-001` and `ENTRA-BREAKGLASS-002` picked any Global Administrator
  who was excluded from a Conditional Access policy, which could be a vendor's
  daily-use account. Without a matching name, an account now has to be excluded from
  at least half of the policies and show two more signs: no license, no mailbox, or no
  recent sign-in. Otherwise the check reports that none was found.
- **Conditional Access exclusions are checked against the other policies.**
  `CA-EXCLUSION-001` failed when an administrator was excluded from one policy, even
  if another enabled policy applied the same control to them. It now fails only when
  a gap is left, and names the policy that covers each other exclusion.
- **Partner groups no longer make admin results incomplete (#1290).** When a partner
  manages the tenant through GDAP, a group in the partner's tenant can hold directory
  roles, and its members can't be read. One such group used to mark **CA User
  Assignments** partial, leave every account's admin status unverified and turn the
  Global Administrator, admin separation and Tier-0/1 checks into Unknown. Those checks
  now evaluate the accounts in the tenant and say which partner group was not checked.
  The Global Administrator count and admin MFA report Review instead of Pass, because
  the partner's members can't be counted. **Conditional Access → By user** names the group.
- **Short errors in the summary CSV and issues log (#1290).** A failed Microsoft Graph
  request was written with its response headers and IDs. Both files now show one line,
  and a 404 no longer advises installing a module. The assessment log keeps the full text.
- **Purview checks say when a role is missing (#1291).** When Purview was connected but the
  account or app had no role for a command, the retention, DLP, label and alert checks
  said to connect to Purview. They now name the role to assign and ask for a connection
  only when no session is open. The assessment log and the issues log list the same
  checks as not evaluated.
- **The OneDrive inventory is no longer partial because of users without a OneDrive (#1299).**
  Each account without a OneDrive, or with a locked one, wrote a warning and marked the
  collector incomplete. Accounts without a OneDrive are now only counted. A locked
  OneDrive is listed with **Lock state** Locked, and has a quick filter on the Inventory
  page. Missing permissions, throttling and server errors still mark it partial.
- **A partial SharePoint inventory says why (#1300).** Every cause used to log the same
  sentence. Hidden names in usage reports, a site list that stopped early, conflicting
  site IDs, unreadable storage and sites found only in the usage report now each have
  their own message, with the number of records and the fix. The issues log shows that
  fix as the action.
- **SharePoint comparisons work on large tenants.** One site that hit a limit made the
  **Changes** view report every permission as a comparison gap. Paths that both
  reviews recorded in fully read libraries are now compared. A path seen in only one
  review is still never called new or removed when a review was cut short.
- **SharePoint sites with extra records are no longer called unexamined.** Sites whose
  permission records went to `_SharePoint-Review-000002.csv` were listed as "without
  permission data". They now have their own count, and each names the file to open.
- **A findings PDF you can read.** Printing the findings listed every framework code
  for every check, so 111 checks took 455 pages. Open checks now print in full, by
  timing and severity, after a one-table action plan, and the rest are listed in a
  table: 41 pages for the same report. Full detail for every check and framework
  controls are options.
- **Owner access of a Microsoft 365 group goes to its owners only (#1388).** SharePoint gives the
  group's owners more access than its members, but the review listed every member as
  having it. It now reads the owner list for that grant and shows it as the group name
  with **owners**. Coverage also says that its count covers libraries, folders and files.
- **SharePoint groups in the review can be matched to their members (#1390).** Microsoft Graph names
  each group twice, and the review kept the ID that no member list uses. Rosters read from
  SharePoint Online or imported from a CSV now match the group that has access.
- **SharePoint usage records without a web address are kept.** Microsoft can leave the
  address out of its usage report even when names are not hidden. App-only runs now
  match those records to sites by site ID instead of dropping their owners and activity.
- **The report header keeps one row whenever it fits.** A white label report with a
  long company name moved its tabs to a second row on screens that had room for
  them. The header now measures the name, logo, tabs and tools: it tightens the
  spacing and drops tool labels first, and stacks the tabs only when they cannot fit.
- **Large and extra large text no longer split words in the report header.** Page
  names, Search and Export could break mid-word on wide screens. The page names now
  move to their own row when the text needs the room, and the default Findings
  columns widen with the text so control names are not cut off.

- **Column headers stay in view while you scroll.** On Findings, Inventory, Details,
  Compliance and Conditional Access, the header row now sticks to the top of the
  window. Inventory tables scroll with the page instead of inside a box, unless they
  have more columns than fit. Those keep their own scroll bars, at nearly the height
  of the window whatever the **Rows per page** setting.
- **Partner access checks no longer pass without evidence (#1285).** Microsoft Graph
  returns an empty partner relationship list to customer tenants, and
  `ENTRA-GDAP-001` and `ENTRA-GDAP-002` read that as "No active partner GDAP
  relationships". `ENTRA-GDAP-001` now also reads the directory roles held by groups
  from another tenant and fails when one holds Global, Privileged Role or Privileged
  Authentication Administrator. When neither source settles the question, both checks
  report Unknown and say where to confirm it. A partner's own tenant is no longer
  scored on its access to customers. Reported by @rp-cloud.
- **Inactive app checks use one 90-day rule and name the apps (#1282, #1283).**
  `ENTRA-ENTAPP-019` flagged only Tier 0 apps with no recorded sign-in, so one last
  used 97 days ago passed as "recent". It now warns after 90 days without a sign-in,
  like `ENTRA-ENTAPP-002`. Both list app names with last sign-in dates. Microsoft's own apps
  no longer count, because a tenant can't remove their credentials; they stay in the
  evidence. Reported by @rp-cloud.
- **Failed Exchange reads no longer look like empty results.** Group Inventory
  could list no Microsoft 365 groups in a tenant that has them, with the collector
  marked Complete and nothing in the log. It now uses a read that succeeds where
  the old one failed, and that took 31 seconds instead of 270 in a live tenant. A
  failed read is reported as a collection gap. The mailbox summary, mail
  flow, email security, mailbox permission and mailbox inventory collectors report
  failed reads the same way, and the mailbox summary shows `N/A` instead of 0 for
  groups it could not count.
- **The evidence package is written with the default output folder.** With a
  relative `-OutputFolder`, which is the default, `-EvidencePackage` and
  `-Comprehensive` looked for the folder in the wrong place and wrote no package.
- **An interrupted run no longer affects the next one in the same window.** A run
  that was stopped left its Exchange Online session open, and the next run then
  reported the unified audit log check as Unknown. Runs now close Exchange Online
  and Purview sessions that are already open before they connect.
- **Runs over an hour show the right duration.** The log, console and summary CSV
  dropped the hours, so 77 minutes read as 17:49. They now show `01:17:49`.
- **Renaming a check no longer drops its accepted risks and attestations.** Decisions
  match on the check's name, so a wording change in a release silently orphaned them.
  They now follow renames, including the self-service password reset check that
  changed its ID in 3.0.0.
- **Admin checks use the right role and license IDs.** Three role IDs were wrong, so
  Teams, Fabric and Exchange administrators were left out of some checks:
  Conditional Access admin role coverage, privileged groups, and separate admin
  accounts. The separate admin account check also looked for one mailbox plan only and
  passed administrators with an Exchange Online Plan 1 or Kiosk mailbox, which includes
  Microsoft 365 Business Premium. Expect new failures where those accounts exist.
- **Printing a report page gives a complete PDF.** Printing from the browser left out
  finding and inventory names, stopped at the 25 rows on screen and kept closed sections
  closed. Every matching row now prints (up to 1,000), sections open, column headers
  repeat, and filters and buttons stay off the paper. Each sheet has the company,
  assessment date, tool version and page number; the executive summary still leaves the
  company out. The Legacy report no longer prints dark text on a dark page.

## [3.1.0] - 2026-12-18

Version 3.1 lets a customer's administrator set up read-only access for an
outside assessor in one command, either with the assessor's multi-tenant app
or with an app created from the assessor's public key. It also automates
several checks that used to need manual review, and includes the fixes found in
the v3.0.0 live runs that were tracked for v3.0.1.

### Added

- **Pre-run check for the app's Entra roles.** Admin consent grants API
  permissions but cannot assign directory roles, so a freshly consented app passed
  the Graph permission check and then quietly lost the Exchange, Purview and
  Defender sections. App-only runs now read the app's active role assignments and
  warn, per section, when Global Reader or Security Reader is missing. The scan
  still runs and collects what it can.

- **Customer-run setup for an outside assessor.** `Grant-M365AssessConsent
  -CreateNew -CertificatePath <file.cer>` creates the app registration with a
  public key that the assessor sends, so the private key never enters the
  customer's environment. At the end it prints the Tenant ID and Client ID to
  send back, and it saves no connection profile on the customer's machine.
  `-AssessorName` names the app `<name> - M365 Security Assessment` and writes
  who owns it and how to remove it to the app's Notes. Every new app now ends
  setup with the steps to remove all access. `-LeastPrivilege` skips the two
  write-capable grants (Compliance Administrator and the Exchange Compliance
  Management role group). See the new section in `docs/user/AUTHENTICATION.md`.
- **Setup fixes found in a lab run.** Setup sign-in no longer goes through
  the WAM broker, which the Graph SDK used even with `MSAL_ALLOW_WAM=0` and
  which failed in terminals without a console window. Setup now signs in to
  Graph once instead of twice. Exchange role groups are now assigned after
  the app is registered as an Exchange service principal; before, adding it
  by display name failed with "Couldn't find object". The Tenant ID printed at
  the end is now the GUID, not the domain that was typed.
- **One-click consent for an assessor's app.** `scripts/Export-AssessorAppManifest.ps1`
  builds the `requiredResourceAccess` block (Graph, Exchange and Purview
  application permissions) to paste into a multi-tenant app's manifest, so
  customers can grant every API permission through one admin consent link.
- **Setup needs two installs, not five.** `Grant-M365AssessConsent` checked for
  `Microsoft.Graph.Identity.Governance`, which it never uses: its directory role
  cmdlets come from `Microsoft.Graph.Identity.DirectoryManagement`, which
  M365-Assess already installs. A customer now runs
  `Install-Module M365-Assess, ExchangeOnlineManagement -Scope CurrentUser`.
- **Customer-run setup for an assessor's multi-tenant app.** `Grant-M365AssessConsent
  -ClientId <assessor app> -MultiTenantApp` adds an app registered in the
  assessor's own tenant to the customer tenant as an enterprise application,
  then grants it the same read permissions and roles. No certificate is sent
  to the customer. Setup prints the Tenant ID and how to remove the enterprise
  application.

### Changed

- **User-created apps and groups are now High-severity findings.** "Users
  can register applications" (`ENTRA-APPREG-001`), "Third-party integrated
  apps restricted" (`ENTRA-APPS-001`) and "Users can create Microsoft 365
  groups" (`ENTRA-GROUP-009`) move from Medium to High. A user-owned app can
  be granted tenant-wide permissions, and user-created groups can be used to
  gain access or share data outside governance. "Users can create security
  groups" (`ENTRA-GROUP-001`) was already High but reported a Warning; it now
  reports a Fail.
- **Admin portal restriction is now evaluated from Conditional Access.**
  "Entra admin center restricted" (`ENTRA-ADMIN-002`) used to come back not
  evaluated, because Graph doesn't return the user-settings toggle. It now
  passes when an enabled Conditional Access policy blocks Microsoft Admin
  Portals for all users except admin roles. It fails when no such policy
  exists, or when the only one is report-only. The toggle on its own hides
  the portal but doesn't block access, though it still counts as a Pass
  when Graph returns it.
- **Conditional Access policy review.** The HTML report now compares coverage
  by client, assignment, resource, platform, location and risk. Inspect
  exclusions, compare potential overlaps and preview report-only policies.
  **By user** explains each policy assignment and exclusion using direct
  targeting, nested group membership and active tenant-wide roles. Open the
  selected user's control coverage to check for other applicable policies.
  **By policy** lists users, explains exclusions and checks whether other
  enabled policies cover the same controls and clients. Modern client
  coverage counts users per control and opens a searchable list of gaps,
  conditional requirements, unresolved assignments and covering policies.
  **Coverage**, **By user**, **By policy** and **Simulate** share account
  filters for counts, searches, drilldowns and impact estimates. The summary
  shows recorded policy states alongside selected accounts grouped by
  member or guest and admin or non-admin status. Choose
  **Members only**, **Guests only** or **Both** and combine with **Admins only**,
  **Non-admins only** or **Both**. The shared filter panel defaults to **Both**
  for each and leaves **Include disabled accounts** off. Admin status uses
  active tenant-wide Entra directory roles, including group assignments and
  roles outside CA policies. Only **Both** includes unverified admin status.
  **Policies** uses compact, expandable rows with direct links to users.
  Policy state and user assignment have separate labels.
  **Simulate** previews disabling a policy or removing one exclusion and
  shows the before-and-after requirements for each user. Legacy client
  counts distinguish explicit blocks from MFA or device requirements
  that basic authentication cannot satisfy.
  The Identity section now produces a sensitive directory snapshot in
  `05b-CA-User-Assignments.csv` using existing Graph read permissions.
  New Entra assessments collect the policy details needed for this view.
  Admin MFA, all-user MFA and legacy authentication findings identify
  exclusions by policy. An enabled MFA policy that excludes an admin role
  now prompts review instead of reporting a missing policy.
- **Per-user MFA is now checked automatically.** `ENTRA-PERUSER-001` (CIS
  5.1.2.1) read no per-user MFA data and always reported Review. It now reads
  every enabled account's legacy per-user MFA state from Microsoft Graph
  (`/beta/users/{id}/authentication/requirements`, 20 accounts per batch). The
  check fails when any account is `enabled` or `enforced` and names those
  accounts. It reports Unknown when it can't read every account. The check uses
  the existing `Policy.Read.All` permission. Delegated runs need Global Reader or
  Authentication Policy Administrator. Tenants with more than 10,000 enabled
  accounts get a verified Fail or an Unknown, never an unverified Pass.
- **Four more manual checks now read their setting.** Each used to report
  Review with a portal path.
  - `ENTRA-DEVICE-006` (CIS 5.1.4.6) reads
    `authorizationPolicy.defaultUserRolePermissions.allowedToReadBitlockerKeysForOwnedDevice`.
  - `ENTRA-ORGSETTING-003` (CIS 1.3.7) checks whether the "Microsoft 365 third
    party storage" service principal is disabled. When the service principal
    doesn't exist, the default applies and third-party storage is allowed.
  - `ENTRA-ORGSETTING-004` (CIS 1.3.9) is now read by the Exchange collector from
    `Get-OrganizationConfig` (`BookingsEnabled`) and the default OWA mailbox
    policy (`BookingsMailboxCreationEnabled`).
  - `TEAMS-APPS-002` (CIS 8.4.1) reads the org-wide third-party and custom app
    settings from `Get-M365UnifiedTenantSettings`. Older MicrosoftTeams modules
    fall back to the Global app permission policy.

  A read that fails reports Unknown, not Review. No new permissions are needed.
- **`ENTRA-ORGSETTING-002` is retired as a duplicate.** CIS 1.3.5 (Forms
  internal phishing protection) is already checked by `FORMS-CONFIG-004`, so the
  Review-only copy is now in `sync-scope.json` `excludedCheckIds`.
- **A failed read no longer looks like a manual review.** About 55 checks
  reported Review when a permission, licence, cmdlet or property was missing.
  They now report Unknown, and Limitations says what couldn't be read and which
  permission it needs. This covers the Intune, Defender, Entra, DNS, Exchange,
  SharePoint, Forms, Purview and incident-readiness collectors. Checks that need
  Entra ID P2 or Intune Plan 2 report NotLicensed when the tenant doesn't have
  the licence. `DEFENDER-PRIORITY-001` and `DEFENDER-PRIORITY-002` now fail when
  Exchange returns no preset policy rules, because that means neither preset
  policy is on. Review now means a person has to look at collected data.
- **Registry fix.** `ENTRA-CLOUDADMIN-001` and `ENTRA-SSPR-002` are now marked
  as automated (`hasAutomatedCheck: true`), which matches what the collector does.

### Fixed

- **ENTRA-ORGSETTING-003 reported Unknown on most tenants.** When the "Microsoft 365
  third party storage" service principal has never been created, third-party storage
  is allowed by default and the check fails. That absent principal was read as a
  missing value, so the result was downgraded to Unknown. It now reports Fail.

- **DNS checks run when Exchange Online cannot connect.** SPF, DMARC, DKIM CNAME
  and MTA-STS lookups need only public DNS, but a failed Exchange connection skipped
  them all. They now run against the verified domains read from Graph, and only
  the checks that need Exchange data are reported as not evaluated. The DLP
  collector also no longer says "no DLP policies found" when it could not read them.

- **ENTRA-ENTAPP-005 no longer fails because of the scan itself.** An outside
  assessor's multi-tenant app needs read roles such as Global Reader, so it is a
  foreign app with directory roles and failed the check on every engagement. The
  app the assessment signs in as (app-only) is now listed separately as expected
  and does not count toward the result.

- **Power BI checks read their settings again.** The collector asked the Power
  BI REST API for `admin/tenantSettings`, which returns 404 on every tenant, so
  all 12 POWERBI checks showed Review. It now reads the Fabric admin API
  (`GET https://api.fabric.microsoft.com/v1/admin/tenantsettings`), follows
  `continuationToken`, reads `enabled`, and uses the correct setting names for
  publish to web, R and Python visuals, sensitivity labels, external data sharing
  and service principal profiles. When the settings can't be read, the checks
  are Unknown and the collector is Partial, with an issues-log entry. Government
  clouds report Unknown until their Fabric API host is confirmed (#1238).
- **Every Partial collector is explained in the issues log.** A Partial
  collector whose warning wasn't recognised (for example, Power Platform needing
  app-only auth) or one run in a child process (Power BI) now gets an entry. A
  Graph failure and the collector's own warning about it are listed once (#1239).
- `ENTRA-SOD-001` no longer fails when no Privileged Role Administrator is
  assigned. It passes with at least two Global Admins and no overlap (#1240).
- `ENTRA-AUTHMETHOD-009` reads `companionAppAllowedState` from the beta
  Microsoft Authenticator configuration (v1.0 doesn't return it). When the setting
  can't be read, the check is Unknown, not Fail (#1241).
- DNS SPF, DKIM and DMARC are NotApplicable on tenants whose only domains are
  `onmicrosoft.com` / `onmicrosoft.us`. GCC High and DoD `onmicrosoft.us` domains
  are no longer checked, which caused a false DMARC Fail (#1242).
- SharePoint settings that weren't returned (SPO-SESSION-001, SPO-SHARING-005,
  SPO-SHARING-006, SPO-B2B-001, SPO-MALWARE-002) are Unknown instead of a
  "Could not verify" Warning. SPO-SHARING-008, which Microsoft Graph doesn't
  expose, is a manual Review instead of a permanent Warning (#1245).
- `ENTRA-BREAKGLASS-001` also looks at users who hold Global Administrator
  through a role-assignable group or a PIM eligibility, so "Emergency Access" /
  "Break Glass" accounts assigned that way are found by name. Before, the
  CA-exclusion fallback could pick a named personal admin (#1243).
- Graph 502 Bad Gateway is retried like 503/504. The Copilot agent catalog
  returns 400 in GCC High and DoD, and that now reports `COPILOT-AGENTS-001` as
  NotApplicable instead of making Entra Security Config Partial (#1244).
- Microsoft Forms admin settings are not offered in GCC High or DoD. There the
  six FORMS-* checks are NotApplicable with no API call; a 400 elsewhere reports
  them Unknown with the reason instead of a Skipped row (#1248).
- The service principal sign-in activity report is only offered in the global
  cloud. In GCC High, DoD and China, `ENTRA-ENTAPP-002` and `ENTRA-ENTAPP-019`
  are NotApplicable instead of a collection warning (#1247).
- A Secure Score 403 now names what is missing: `SecurityEvents.Read.All`, and
  for delegated runs a role that can read Secure Score (#1247).
- A tenant without a workload's licence no longer shows dozens of failed
  collectors. Collectors that declare `LicensedBy` (the Intune collectors and
  Real-time Scanning, SharePoint and OneDrive, Teams Access and Teams Inventory)
  aren't run when the tenant has no active plan for that workload; their checks
  are NotLicensed and the collector is Complete. When the plans can't be read,
  Intune's "Request not applicable to target tenant" and SharePoint's "Tenant does
  not have a SPO license" answers have the same effect, also for Unknown rows in
  other collectors such as Critical Exposure. The console marks those collectors
  "(not licensed)" and the summary lists them on one line. DKIM is NotLicensed
  when there is no Exchange Online plan (#1246).

## [3.0.0] - 2026-12-18

Version 3.0 introduces a redesigned six-view report and changes what the
default HTML file contains. This release also completes
**Compromise Indicators**, adds Power Platform and Copilot checks, and brings
OSCAL exports, assessment gates and drift alerts to automated runs.

### Upgrade notes

- **Keep Full reports private.** The default HTML includes approved CSV records
  and available workbook and bridge JSON exports. Working and finalized copies
  retain those files. Choose `-ReportMode Lightweight` to keep sources separate.
  Both modes contain sensitive findings. Use `-ReportMode Legacy` for the previous
  interface during this release. Existing HTML files stay unchanged (#1202, #1210).
- **Collector commands remain available.** Version 3.0 retains all 13 deprecated
  commands for compatibility. Migrate to `Invoke-M365Assessment -Section` when
  updating your scripts (#782).
- **Review collection access.** Power Platform needs app-only access and one-time
  registration. The optional Compromise section adds Identity Protection and
  audit permissions. See the setup and consent changes below (#1165, #1167).
- **Check existing baselines.** Missing evidence can now produce Unknown. The
  Changes view flags a loss of assurance when a previously passing check can no
  longer be evaluated. Review incomplete collection before interpreting score
  changes (#1115, #1118).

### Added
- **Teams settings are read through Teams PowerShell**. Sixteen Teams external access,
  cloud storage, guest and meeting checks called Graph endpoints that do not exist, so they
  were Skipped on every tenant. The Collaboration section now also connects to the
  `MicrosoftTeams` module and reads `Get-CsTenantFederationConfiguration`,
  `Get-CsTeamsClientConfiguration` and `Get-CsTeamsMeetingPolicy`, and TEAMS-REPORTING-001
  grades `AllowSecurityEndUserReporting` instead of asking for a manual review. Install
  `MicrosoftTeams` (the module check lists it); app-only runs use the same certificate and
  need the Global Reader or Teams Administrator role, which `Grant-M365AssessConsent`
  already assigns. Without the module, the checks show as not collected with the reason.
  Tenants with no active Teams service plan skip the Teams sign-in entirely.
- **Evidence package carries OSCAL and gate results (#1193)**. `-EvidencePackage` now
  includes `oscal-assessment-results-<framework>.json` and `gate-result.json` when the run
  wrote them, listed in `manifest.json` and `run-metadata.json`. With `-Redact`, the OSCAL
  document is redacted and its UUIDs are replaced with random ones, so it stays valid
  OSCAL with intact cross-references (`ConvertTo-RedactedOscalJson`).
- **CMMC Level 2 and NIST SP 800-171 Rev. 2 in the OSCAL export (#1190)**.
  `-Framework nist-800-171` and `-Framework cmmc` (also on `-OscalFramework`). NIST
  publishes no OSCAL catalog for 800-171 Rev. 2, so `controls/oscal/` ships generated
  catalogs for both (110 controls each, verbatim requirement text, validated against
  the OSCAL 1.1.3 catalog schema), built by `scripts/Build-OscalCatalogs.ps1`. CMMC
  Level 1 ids are covered by their Level 2 counterparts; Level 3 is not exported yet.
- **OSCAL assessment-results export (#960)**. `Export-M365AssessmentOscal` and
  `Invoke-M365Assessment -OscalFramework nist-800-53|fedramp` write an OSCAL 1.1.3
  assessment-results document: one observation per check (tenant as subject, observed
  and expected values as evidence, assessor decisions as properties) and one finding per
  mapped NIST SP 800-53 Rev. 5 control objective (not-satisfied on any Fail/Warning,
  satisfied when every determinable check passed). `import-ap` points at a back-matter
  placeholder unless `-AssessmentPlanHref` is given. Deterministic UUIDv5 identifiers.
  Validated in tests against the NIST OSCAL 1.1.3 schema; sample in
  `docs/reference/samples/`. Guide: `docs/user/OSCAL-EXPORT.md`.
- **Schema change guard (#960)**: `schemas/schema-versions.json` records a content hash
  per published schema version, and CI fails when a schema changes without a
  `schemaVersion` bump or a producer writes a different version than its schema.
- **Continuous compliance: CI gate mode and drift alerts (#954)**.
  - `-FailOn Critical|High|Medium|Low|Regression` turns a run into a pipeline gate.
    A severity fails on unwaived Fail/Warning findings at that severity or worse;
    `Regression` fails on Pass to Fail/Warning drift since the previous baseline and
    turns on `-AutoBaseline`. Active assessor decisions (accepted risks, attestations)
    never block. Documented exit codes under `-NonInteractive`: 0 pass, 1 run failure
    (including a collector that failed or was skipped with an error), 2 findings over
    threshold, 3 regression. Interactive sessions get the gate result object instead
    of an exit. The verdict is written to `_Gate-Result.json` before outputs are sealed.
  - `-AlertWebhook` (with `-AlertWebhookType Auto|Teams|Slack|Generic` and
    `-AlertOn Change|Always`) posts the drift and gate summary as a Teams Adaptive Card
    (Workflows webhooks), Slack Block Kit, or plain JSON, linking the GitHub Actions or
    Azure DevOps run. A failed post is a warning and never changes the exit code.
  - Pipeline templates in `templates/ci/` (GitHub Actions and Azure DevOps: daily
    QuickScan, weekly full run, certificate auth, baselines kept between ephemeral
    runs, reports as artifacts) and a walkthrough in `docs/user/CICD.md`.
- **Compromise Indicators completed (#1054)**: five more hunt checks, so the section
  now covers all 16 planned indicators.
  - `IOC-APPOWNER-001` (#1112): owners added to applications and service principals
    in the window, leaving out the owner entry written when an account registers its
    own app. Directory audit log, no new permission.
  - `IOC-RISKYUSER-001`, `IOC-RISKYSP-001`, `IOC-RISKEVENT-001` (#1056): Entra ID
    Protection users at risk or confirmed compromised, risky service principals, and
    high-risk or token-theft detections. Read in full (no first-page sampling); users
    and detections report NotLicensed without Entra ID P2. Adds
    `IdentityRiskyUser.Read.All`, `IdentityRiskyServicePrincipal.Read.All` and
    `IdentityRiskEvent.Read.All` to the opt-in Compromise section only.
  - `IOC-AUDITOFF-001` (#1110): unified audit ingestion, organisation mailbox auditing
    or a mailbox's auditing switched off, or a mailbox audit bypass enabled, in the
    window. Searches the unified audit log (`ExchangeAdmin` records); more than 50,000
    matches or a failed search reports Unknown. Adds `Compliance Management` (View-Only
    Audit Logs) to the Compromise section's Exchange role groups.
  - Two new Compromise collectors run these: Identity Protection (Graph) and Audit Log
    (Exchange Online). App registrations need `Grant-M365AssessConsent` re-run once.
- **`Grant-M365AssessPowerPlatformAccess` setup cmdlet**: registers the assessment app
  as a Power Platform management app, the one-time step the `PowerPlatform` section
  needs. Installs the Power Apps admin module on request (`-InstallModule`), signs in
  interactively, skips an app that is already registered, and verifies the result.
  Tenant-mutating, so it asks for confirmation unless `-Force` is given.
- **Power Platform collector (#1095)**: new `PowerPlatform` section evaluates the nine
  CISA SCuBA Power Platform policies through the Power Platform admin API:
  environment and trial environment creation (`PP-ENVCREATE-001`, `-002`), DLP coverage
  of the default and non-default environments (`PP-DLP-001`, `-002`), tenant isolation
  and its allowlist (`PP-ISOLATION-001`, `-002`), Content Security Policy (`PP-CSP-001`,
  manual), Power Pages creation (`PP-PORTALS-001`) and Share with everyone
  (`PP-SHARE-001`). It runs with app-only credentials after a one-time
  `New-PowerAppManagementApp` registration; without them the checks are reported as not
  evaluated with setup guidance. MS.POWERPLATFORM coverage goes from 0 to 9 of 9. New
  report domain: Power Platform.
- **Group-by-lookup framework taxonomy (#1098)**: the report's framework breakdown
  supports `groupBy: control-lookup`, where the framework JSON maps each control ID to
  its group (`controlGroups`). CheckID uses it to group the DISA STIG view by CAT I, II
  and III, because STIG V-numbers carry no category.
- **Copilot governance checks (#1140, #1141, #1142, #1143)**: `COPILOT-DLP-001` fails
  when no DLP policy targets the Microsoft 365 Copilot location and warns when the only
  Copilot policies run in simulation or have no blocking rule. `COPILOT-WEBSEARCH-001`,
  `COPILOT-OPENFILES-001` and `COPILOT-HARMFUL-001` read the Copilot tenant policy
  settings; that API accepts delegated sign-in only, so app-only runs report them as not
  evaluated. `COPILOT-AGENTS-001` lists unblocked custom, shared and third-party agents
  from the agent catalog (NotLicensed without Agent 365), and `COPILOT-AGENTGOV-001`
  asks for a manual check of agent publishing and sharing controls, which Graph exposes
  only through Tenant Configuration Management snapshots. Copilot checks report
  NotLicensed without Copilot seats. New application permission:
  `CopilotPackages.Read.All`.
- **Microsoft 365 Backup check (#1097)**: `BACKUP-ENABLED-001` now runs. It passes
  when Microsoft 365 Backup is enabled with at least one active protection policy, warns
  when it is enabled but protects nothing, and fails when it is disabled. A tenant where
  Backup was never set up answers `AppNotRegistered`; that is reported as not evaluated
  with setup guidance, never as Pass. NotApplicable in GCC High, DoD and China. New
  application permission: `BackupRestore-Configuration.Read.All`.
- **CIS v7 app management policy and SSPR checks (#1148, #1151)**: `ENTRA-APPMGMT-001`
  to `-004` read the tenant default app management policy and fail when client secret
  addition is allowed, secrets or certificates can live longer than 180 days, or custom
  secrets are allowed (CIS v7 5.1.5.3 to 5.1.5.6; enforcement needs Workload ID
  licensing, so the checks report the configured state). `ENTRA-SSPR-004` to `-007`
  ask for a manual check of SSPR reset methods, registration and re-confirmation, and
  reset notifications, which Graph does not expose (CIS v7 5.2.4.2 to 5.2.4.5).
- **CIS v7 Conditional Access checks (#1149)**: `CA-SIGNIN-FREQ-002` (sign-in
  frequency for all users, 5.2.2.13), `CA-NAMEDLOC-003` (trusted named locations
  defined, 5.2.2.14), `CA-GEOBLOCK-001` (an enabled policy blocks by country location,
  5.2.2.15), `CA-TOKENPROT-001` (Token Protection required, read from the beta CA
  endpoint, 5.2.2.16) and `CA-AUTHTRANSFER-001` (authentication transfer blocked,
  5.2.2.17).
- **CIS v7 groups, lockout, Authenticator, Outlook and AIR checks (#1150, #1152)**:
  `ENTRA-GROUP-009` fails when everyone can create Microsoft 365 groups (5.1.3.4);
  `ENTRA-PASSWORD-006` checks the smart lockout duration is at least 60 seconds
  (5.2.3.9); `ENTRA-AUTHMETHOD-009` fails unless Authenticator on companion apps is
  disabled (5.2.3.10); `EXO-OWA-002` fails OWA policies that let users add personal
  accounts or calendars (6.3.2). `ENTRA-GROUP-007`/`-008` (My Groups, 5.1.3.2-3) and
  `DEFENDER-AIR-001` (AIR remediation, 2.4.5; not licensed without Defender for
  Office 365 Plan 2) ask for a manual check, since Graph does not expose them.
- **CIS Microsoft 365 v7.0.0 report view, now the default headline (#1096)**: the
  report and CheckID sync pick up the new `cis-m365-v7` framework (CheckID 3.6.0;
  139 of 160 v7 recommendations mapped). With no `-HeadlineFramework`, reports
  open on CIS v7 when it is present and fall back to v6.0.1, which stays
  selectable. The framework sync now skips a framework file a CheckID tag does not
  have instead of saving the 404 page.
- **Microsoft 365 Copilot licence inventory (#1139)**: `COPILOT-LICENSE-001` reports
  how many Copilot seats are purchased and assigned, detected by service plan so
  enterprise, business and add-on SKUs all count. It is the first Copilot check from
  the governance spike (#1099) and the licence gate for the ones that follow.
- **Partner and cross-tenant access checks (#957)**: `ENTRA-GDAP-001` fails a live
  partner GDAP relationship that grants Global, Privileged Role or Privileged
  Authentication Administrator; `ENTRA-GDAP-002` warns when one auto-extends;
  `ENTRA-XTAP-001` warns when the default cross-tenant policy trusts MFA or device
  claims from every external tenant; `ENTRA-XTAP-002` lists partner tenants that are
  trusted or auto-redeem invitations for review. The Identity section now requests
  `DelegatedAdminRelationship.Read.All`; without it the GDAP checks report Unknown.
- **Windows encryption, update ring and script execution checks (#1125)**:
  `INTUNE-ENCRYPTION-001` passes when an assigned compliance, endpoint protection or
  disk encryption policy requires BitLocker; `INTUNE-UPDATE-001` passes when an
  assigned update ring defers quality updates by 7 days or less (warns on longer or
  paused rings); `INTUNE-MOBILECODE-001` reads "Turn on Script Execution" from assigned
  settings catalog policies and passes AllSigned, RemoteSigned or disabled scripts.
  Policies that cannot be read report these checks as Unknown.
- **Five workload checks (#1124)**: `TEAMS-GUEST-001` reads org-wide Teams guest
  access (off passes; on asks you to confirm guest calling, meeting and messaging are
  limited); `SPO-CUIACCESS-001` fails SharePoint external sharing wider than existing
  guests, for CUI handling; `SPO-SWAY-001` asks for a manual check of Sway external
  sharing, which no API exposes; `POWERBI-SERVICEPRINCIPAL-001` fails the Fabric setting
  that lets every service principal create workspaces, connections and deployment
  pipelines (CIS 9.1.12); `DEFENDER-CLOUDAPPS-001` reports whether Defender for Cloud
  Apps is licensed and asks you to confirm its Microsoft 365 connector and policies.
- **Privileged group, hybrid admin and emergency access checks (#1123)**:
  `ENTRA-GROUP-004` fails dynamic groups in a Tier-0/1 role or a Conditional Access
  policy whose rule uses an editable profile attribute such as department;
  `ENTRA-GROUP-005` fails Conditional Access exclusion groups and role-holding groups
  that are not role-assignable; `ENTRA-HYBRID-002` fails on-premises synced accounts
  that hold a Tier-0/1 role (directly, through a group or PIM-eligible);
  `ENTRA-BREAKGLASS-002` lists the emergency access accounts and their last sign-in
  for review, since alert rules are not readable through Graph.
- **Tier-0 PIM activation checks (#1120)**: `ENTRA-PIM-006` to `ENTRA-PIM-010` read the
  PIM role policies for Global Administrator, Privileged Role Administrator and
  Privileged Authentication Administrator and check activation duration (4 hours or
  less), justification, MFA on activation, expiring eligible assignments and admin
  notification. A role whose policy cannot be read turns the check to Review;
  without Entra ID P2 the checks report Not licensed.
- **Four more framework views (#1093)**: NIST SP 800-171 Rev 2, ISO/IEC 27017,
  EU NIS2 and EU GDPR now appear in the HTML report, the XLSX matrix and the
  framework catalog, and work with `-HeadlineFramework`. The registry already
  mapped checks to them (284, 263, 80 and 11 checks); only the framework
  definitions were missing. The CheckID sync now fetches these files.
- **Four tampering indicators in the Compromise section** (#1057), all read from the
  directory audit log with the access the section already has:
  `IOC-FEDERATION-001` (domain federation or authentication changes),
  `IOC-CATAMPER-001` (Conditional Access policies deleted, turned off, set to
  report-only or given new exclusions, and security defaults changes),
  `IOC-MFAMETHOD-001` (authentication methods or Temporary Access Passes created by
  an administrator or another account, or registered within 24 hours of an admin
  password reset) and `IOC-PARTNER-001` (delegated admin partners and cross-tenant
  access or sync changes). Like the first six, they report Unknown rather than Pass
  when an audit query fails.

- **`IOC-TRANSPORT-001`: transport rules sending mail outside the organisation**
  (#1111). One tenant-wide `Get-TransportRule` read flags rules that redirect,
  blind-copy, copy, add a recipient or send for approval to an address outside the
  accepted domains, resolving mail contacts to their external address. Runs in the
  Compromise mailbox scope with no new permission.

- **Five Entra authentication checks that were mapped but never ran** (#1121):
  `ENTRA-AUTHMETHOD-005` (authentication methods policy migration complete),
  `ENTRA-AUTHMETHOD-006` (users can report suspicious MFA prompts),
  `ENTRA-AUTHMETHOD-007` and `-008` (Temporary Access Pass enabled, and single-use),
  read from the authentication methods policy the collector already fetches, and
  `ENTRA-SSPR-002` (self-service password reset turned off for administrators), read
  from `authorizationPolicy.allowedToUseSSPR`. No new permission.
- **Four Entra checks that were mapped but never ran** (#1122):
  `ENTRA-CONSENT-005` and `-006` (admin consent requests have reviewers, and reviewers
  are notified), `ENTRA-APPS-003` (legacy MSOnline / Azure AD PowerShell blocked,
  `authorizationPolicy.blockMsolPowerShell`) and `ENTRA-SESSION-001` (the "Stay signed
  in?" prompt hidden, CIS 5.1.2.5, read from company branding; a tenant without custom
  branding shows the prompt and fails). No new permission.
- **Catalog coverage in COVERAGE.md** (#1094). A new section shows, for each
  framework, how many catalog controls the checks that run are mapped to, as a share
  of the catalog. Mapped IDs are normalized to the catalog's granularity first (SOC 2
  points of focus, CMMC objectives, PCI DSS sub-requirements, MITRE sub-techniques),
  so no framework goes past 100%. IDs outside the catalog (CMMC Level 3, NIST 800-171
  NFO controls, ISO management clauses, stale SCuBA policies) are counted and listed,
  and the SCuBA pillar table gains "In catalog" and "Stale" columns once the framework
  file lists its policies (CheckID 3.5.0). A methodology note says what the
  percentage means and what it does not.
- **SPF enforcement check `DNS-SPF-002`** (Medium). `DNS-SPF-001` still checks only that a record exists (CIS 2.1.8). The new check fails `+all`, `?all`, records with no `all`, two `v=spf1` records, and records needing more than 10 DNS lookups (counted through `include:` and `redirect=`). It warns on `~all` unless DMARC is at `p=quarantine` or `p=reject`, matching CISA SCuBA MS.EXO.2.2v3.
- **MTA-STS check `DNS-MTASTS-001`** (Low). For each domain with a real MX it reads the `_mta-sts` record and fetches the HTTPS policy. It fails on a missing record, an unreachable or invalid policy, `mode: none`, or an `enforce` policy whose `mx:` lines miss a live MX host. It warns on `mode: testing`. TLS-RPT gaps are listed in the result but not scored.
- Both checks are registered upstream in CheckID (Galvnyz/CheckID#430) and carried as local extensions until the next CheckID sync.
- **Email DNS gaps reach the Briefing**. Open SPF, DKIM, DMARC, MX and zone checks
  from every roadmap lane are grouped into one Briefing priority. The group ranks
  second when a domain can be spoofed (SPF missing, or DMARC missing or at `p=none`)
  or two or more DNS checks are open, third otherwise, and never above the most
  severe group.
- **Compromise-only Briefing**. A run that collected only Compromise Indicators
  leads the Briefing with how many checks found signs of compromise, Flagged, Clear,
  Not evaluated and Lookback tiles, and the most serious flagged checks first,
  instead of empty configuration tiles.

### Changed

- **Briefing and Actions.** Expand the top priority, a chart count or the critical
  checks list to review evidence in place. The chart counts open checks across
  all priorities in the featured lane. The collection indicator opens
  **Assessment → Collection** for errors and excluded sources. Actions opens the
  **Now**, **Next** and **Later** roadmap, with **List** available for focused
  review. Compact and Comfortable spacing apply across all six views.
- **ISO 27001 view labelled as Annex A reference controls (#871)**: the `iso-27001`
  framework is now "ISO/IEC 27001:2022 Annex A (reference controls)", and its description
  says a Fail is not a certification finding. ISO 27001 and ISO 27002 keep the same control
  IDs on purpose, because both standards number the Annex A controls identically. The
  mapping audit test now asserts this in place of the skipped divergence check.
- **Framework findings lead with that framework's controls.** Findings opened from
  a framework (for example HIPAA · Fail, a family or a control) show that
  framework's control number first in the Control # column, and sort by it, with
  other frameworks' controls behind "+N more". A framework filter or a search
  still takes precedence.
- **Inventory tables page faster**. The directory and policy inventory tables add
  First and Last buttons, a Rows per page choice (12, 25, 50, 100 or All) and a
  "Showing x-y of n" line. Larger pages scroll inside the table with a fixed header.
- **Compromise indicator findings read top to bottom**. Each card leads with what
  was found and how much of the audit data was examined, then Why it matters and
  What to do, with retention and blind spots in a collapsed Scope and limits block.
  The events table shows UTC times newest first and drops empty columns.

### Fixed

- **Collection gaps found in live runs are closed**. Microsoft Forms phishing protection
  and Bing search are read from their real Graph property names, so FORMS-CONFIG-004 is no
  longer a false Fail and FORMS-CONFIG-006 is evaluated. Teams chat resource-specific consent
  is read from the beta app settings resource that carries it. Communication compliance is
  read with `Get-SupervisoryReviewPolicyV2`; when the account cannot see that cmdlet, the
  check names the Communication Compliance role group it needs. LinkedIn account connections
  has no Graph read API and is now a manual check with the portal path. The Copilot policy
  checks get the delegated `CopilotPolicySettings.Read` scope they need. An empty sign-in
  lookup for an emergency access account no longer marks the Entra collector incomplete, and
  the `Get-LabelPolicy` "Force Validate not set" warning is no longer logged.
- **`Grant-M365AssessConsent` reported denied permissions as added**. A 403 from the Graph
  permission grant was a non-terminating error, so it skipped the failure handling and the
  summary said "All permissions configured successfully" with `TotalFailed 0`. Denied grants
  are now counted as failed, and a run without `-AdminUpn` explains that the app cannot grant
  itself permissions. The Graph-only help example now includes `-AdminUpn`. It also now grants
  `Agreement.Read.All` and `SecurityAlert.Read.All`, which the assessment's startup scope
  check required but setup never added; a test keeps the two lists in step. The
  `Purview.ApplicationAccess` grant now looks on the Azure Purview service principal, so
  setup no longer reports that role as not found.
- **Microsoft 365 Backup is not graded until it is turned on**. Backup is a separately billed
  add-on, so a tenant that never set it up, or has the service disabled, now shows
  BACKUP-ENABLED-001 as Not applicable instead of Unknown or Fail. Once it is on, the check
  still warns when no protection policy is active. Interactive sign-ins can't read Backup
  status at all (Microsoft refuses them whether or not it is set up), so an interactive run
  shows it as not collected and says to use a certificate profile.
- **Evidence package dropped OSCAL and gate results with a Full report**. The #1193
  check treated every Full (candidate) report as unverifiable, so the default report mode
  left both out. They are now kept when the run's provenance records them and the report
  with matching hashes.
- **`-CompactReport` works with `-ReportMode Legacy` again**. The switch, which `-QuickScan` also
  turns on, only reached the six-view report. The legacy report now leaves out the
  overview, posture, scoring, trend, framework, domain and appendix sections, says so in a
  note at the top, and drops them from the navigation.
- **Exchange Online and Purview no longer fail on a WAM broker crash**. With
  ExchangeOnlineManagement 3.10+/3.11 in pwsh on Windows, interactive sign-in could
  fail at once with "Object reference not set to an instance of an object", skipping
  every Email, Defender and Purview collector. Graph's broker runtime, loaded first,
  breaks the EXO broker in the same process (MSAL.NET #6228), and retrying with
  `-DisableWAM` after that failure still reached the broker. Interactive Exchange and
  Purview sign-in now always uses `-DisableWAM` from the first connect. Connection
  errors in the log now include the original exception.
- **Entra Security Config no longer reports expected Graph answers as collection
  problems**. A 404 for an unactivated directory role, a missing user or group, or a
  tenant without custom branding, and the Agent 365 licence 403 on the Copilot catalog,
  are handled by the checks and no longer add GraphCollectionIncomplete issues or mark
  the collector Partial (`Invoke-SafeGraphRequest -NotFoundOk`).
- **Password protection and access review checks no longer go missing**. A tenant with
  no "Password Rule Settings" object now gets ENTRA-PASSWORD-002/003/004 scored against
  the Entra defaults, and a tenant with no access reviews now gets ENTRA-PIM-002/003 as
  Fail instead of no row.

- **Redacted evidence packages leaked tenant identifiers (#1197)**. Guest UPNs
  (`#EXT#`) now match the address rule; the tenant's verified, default and initial
  domains (and its SharePoint hosts) are replaced with `<domain-…>` tokens; and the real
  organization name is redacted, not only the onmicrosoft prefix. Names and domains are
  read from the run's `01-Tenant-Info.csv`. Redaction functions take `-TenantDomains`
  and several `-TenantDisplayName` values.

- **GitHub Actions template now exits with the gate's code (#1198)**. The assessment step
  ran under `shell: pwsh` (`pwsh -Command`), which turns any non-zero exit into `1`, so
  codes `2` and `3` were indistinguishable. It now writes the script to `$RUNNER_TEMP` and
  runs `pwsh -File` from bash. CICD.md notes the `-Command` behaviour.

- **Compromise indicator results are more accurate (live dev-tenant run)**.
  IOC-CONSENT-001 lists only the high-impact scopes each consent added. It no longer
  lists every scope already on the grant, and a consent and the grant it writes now
  appear as one row. IOC-MFAMETHOD-001 names the application when an app reset the
  password; it showed a blank name before. It also shows one row per sign-up, with
  the methods registered, instead of one row per audit event. IOC-APPOWNER-001 names
  service principal owners, reads the app name from the audit record, and leaves out
  an owner that an application set on a service principal it had just created.
  IOC-RISKYSP-001 now uses the same medium-or-high threshold as IOC-RISKYUSER-001.
  Every indicator time is ISO 8601 UTC (`2026-12-18T05:02:35Z`); some showed a US
  date with no zone before. Indicator rows carry a Confidence value based on what
  the check could examine. The "No CheckId-mapped findings" message is no longer a
  warning on Compromise-only runs. Mailbox rule collection reports progress for each
  mailbox, with the time left.
- **Compromise collectors no longer backfill each other's checks**: the four Compromise
  collectors run one script in different modes. When one went Partial (for example
  Identity Protection without its scopes), the not-evaluated backfill added Unknown rows
  for the other modes' checks too, so the JSON and HTML showed each of those checks twice.
  Collectors that share a script now declare `CheckIds` in `AssessmentMaps.ps1`, the
  backfill and skip paths only cover those, and a test keeps the lists in step with
  the script.
- **Permission deficits labelled AppOnly for certificate runs**: an app-only token lists
  its app roles as scopes, so `_PermissionDeficits.json` recorded such runs as
  `Delegated`. It now follows the Graph context's auth type.
- **XLSX warning on Compromise-only runs** now says the workbook has the Compromise
  Indicators sheet instead of only collector status and assessor records.
- **CheckID 3.5.0 sync**: the SSPR "enabled for all users" check (CIS 5.2.4.1) now
  reports as `ENTRA-SSPR-003`, its upstream ID. Upstream `ENTRA-SSPR-001` became the
  registration campaign check, which `ENTRA-MFA-001` already covers, so it is excluded
  as a duplicate. HIPAA criteria keys stay bare CFR numbers (`164.308`) after the sync
  so section coverage keeps matching.

- **Coverage counts only include checks that run** (#1091). The registry carried 56
  checks that no collector emits, so their framework mappings counted toward coverage
  without anything being assessed. 29 were upstream duplicates of live checks (the 14
  `PBI-*` duplicates of `POWERBI-*` had come back on a CheckID sync after #585, plus
  pre-v2 Exchange checks superseded by Defender and DNS checks); they are removed, and
  the CheckID sync and `Import-ControlRegistry` now drop them through
  `excludedCheckIds` in `controls/sync-scope.json`, which also points
  `sku-feature-map.json` detection checks that named a duplicate at the live check. The other 27 are real checks not
  built yet, allowlisted in the new `controls/planned-checks.json` against issues
  #1097 and #1120-#1125. A new Pester guard fails CI when a registry check has
  neither an emitting collector nor an allowlist entry. README now counts 247 checks
  that run (was 303 registered), and COVERAGE.md shows registered vs emitted per
  collector.

- **`-Section All,Compromise` dropped Compromise without a warning**: expanding
  `All` replaced the whole section list, so any section named alongside it was
  lost. Compromise is still never implied by `All`, but naming it next to `All`
  now runs it.
- **Bridge JSON is written on runs without the Tenant section** (#1061). A
  `-Section Compromise` run skipped `_Assessment_<domain>.json` because the tenant
  ID came only from the Tenant section. The report now falls back to the connected
  tenant ID (passed by the orchestrator, or read from the assessment log when a
  report is regenerated), writes `tenantId: null` if none is known, and report
  warnings are logged at WARN in `_Assessment-Log_*.txt` instead of only on screen.
- **SOC 2 `S-04` reported a false Fail for admin phishing-resistant MFA**: it
  looked up each Global Administrator with `$filter=id eq '...'`, which the
  registration report rejects with HTTP 400, and the error was swallowed, so
  every admin counted as lacking phishing-resistant MFA. It also only accepted
  the `fido2SecurityKey` spelling for FIDO2. Each record is now read by id, all
  FIDO2, passkey, Windows Hello and certificate spellings count, and an admin
  whose record cannot be read gives Review instead of Fail. `ENTRA-ADMIN-004`
  accepts the same method names. Found while fixing #1073.
- **A bad `-AssessmentDecisionsPath` no longer costs the reports from a completed
  run.** A missing or malformed decisions file now fails before any connection
  work. A tenant mismatch, or a run where the tenant GUID was not collected, skips
  the decisions with a warning and still writes the HTML and XLSX reports. Runs
  without the Tenant section now check decisions against the Graph tenant GUID,
  and regenerating such a folder's reports uses its saved decisions.

- **Findings showed default impact, rationale, references and effort** (#1052):
  the registry loader dropped those fields, so every finding read as medium
  effort with no narrative or links. They now come from the CheckID entry, with
  effort mapped from its complexity (1-2 small, 3 medium, 4-5 large), which also
  moves some findings between the Now, Soon and Later remediation lanes. The
  finding's MITRE ATT&CK panel now reads the framework mapping: it lists the
  parent techniques when there are eight or fewer, otherwise their count.

- **Baseline drift compared the wrong rows and hid lost assurance** (#1051):
  rows were paired on the sub-numbered CheckId, which follows collection order,
  so adding, removing or reordering one policy compared others against the wrong
  baseline row. Rows are now paired on the check and its Setting name. A check
  that passed at baseline and is now Unknown, Skipped, Review or not licensed is
  reported as **Loss of assurance** instead of Modified, and across registry
  versions a check the registry still defines that produced no rows is Removed,
  not SchemaRemoved.

- **More checks passed on data that could not be read** (#1048):
  `EXO-SHAREDMBX-001` counted a shared mailbox whose account lookup failed as
  disabled, and read only the first 100 shared mailboxes; it now reads all of
  them and reports Unknown when any account could not be checked. The Critical
  Exposure admin checks (`ENTRA-STALEADMIN-001`, `ENTRA-SYNCADMIN-001`,
  `CA-EXCLUSION-001`, `ENTRA-ROLEGROUP-001`) passed on whichever admin roles
  were readable; they now report Unknown when a role lookup failed, and admins
  whose sign-in activity could not be read are no longer listed as never
  signed in. `ENTRA-ADMIN-004` reports Unknown instead of disappearing when the
  Global Administrator list or registration lookup cannot be read.

- **Checks reached a verdict on weaker evidence than their name implies** (#1050):
  - 31 checks in Teams, Forms, SharePoint, Entra, Exchange, Defender and
    Intune passed when the setting they read was missing from the response
    (a missing number compared with `-le N` is true in PowerShell). They now
    report Unknown and name the missing property (`Add-Setting -RequiredValue`).
  - `ENTRA-DEVICE-004` read a property the device registration policy does not
    have and always passed; it now reads which registering users become local
    administrators.
  - `CA-MFA-ALL-001` counted "MFA or compliant device" as requiring MFA and
    ignored exclusions and app scope; `CA-LEGACYAUTH-001` ignored targeted users,
    exclusions and which legacy clients were blocked. A policy now passes only
    when it covers all users and all cloud apps; a narrower one is Review.
  - `CA-STALEREF-001` checked only the first 50 referenced groups; it now checks
    all of them. `EXO-AUDIT-003` states its 50-mailbox sample.
  - Custom Defender policies with no rule, or a disabled rule, were scored as if
    they protected someone; they now get one "Not applied" Info row.
  - DNS SPF, DKIM, DMARC and MX passed "0/0" when every domain failed to
    resolve; they now report Unknown.
  - `EXO-ADDINS-001` was Review for every tenant because it matched the
    `MyBaseOptions` role. `ENTRA-CLOUDADMIN-002` knew only four E3/E5 SKUs; it
    now reads each license's service plans.

- **Checks that hit an error disappeared from the report and the score** (#1049):
  when a collector logged a problem and carried on, the check that needed the
  failed call produced no row, so a reader could not tell a skipped check from
  one that does not exist. Each such check now appears as **Unknown** ("Not
  evaluated: collection error", with the problem under Limitations), also when
  a collector stops with an error or its service is not connected. The HTML
  report, the JSON and the XLSX all include these rows, and a collector with any
  not-evaluated row is shown as Partial.
- **Compare frameworks stays put.** The Compare frameworks tab now has an Add
  framework button below the list. Removing a framework, clearing the selection or choosing
  another framework in the Framework picker keeps the current tab instead of
  returning to By family.

### Removed

- `Export-ComplianceOverview`, the pre-React compliance overview renderer. Nothing
  called it, so the licence-gating list it read never reached a report (#1052).

## [2.15.0] - 2026-12-16

Opens **Compromise Indicators** with an opt-in hunt for signs of an existing
compromise, advances **Trust at Scale** by reporting Unknown instead of a score
when data cannot be read, rebuilds the posture tiles from findings, and fixes the
community-reported count and status bugs (#1070-#1076).

### Upgrade notes

- **`WithMFA` in the user summary CSV is renamed `SignedIn`** (#1071). It always
  counted recorded sign-ins; MFA registration remains in `03-MFA-Report.csv`.
  Update any script that reads the old column.
- **More checks can report Unknown** (#1048, #1084). Checks whose data source
  could not be read no longer score as Pass or Fail, so counts may shift from
  Pass/Fail to Unknown on tenants with missing permissions. App sign-in checks
  now read the service principal sign-in report (AuditLog.Read.All, already
  requested by the Entra section).
- `-EvidencePackage -Redact` packages created by earlier versions should be
  treated as unredacted (see Security).

### Added

- Repeatable offline release validation using sample CSVs, two AutoBaseline runs,
  generated HTML/React and XLSX checks, folder/log checks, and artifact hashes.
  CI retains validation artifacts; human live-tenant release checks remain separate.
- **Compromise indicators (opt-in `-Section Compromise`)**: a first hunt for signs
  that a tenant is already compromised. Six checks: inbox rules forwarding to
  external domains (`IOC-INBOXRULE-001`), inbox rules that hide mail
  (`IOC-INBOXRULE-002`), external mailbox forwarding (`IOC-FORWARD-001`),
  high-impact consent grants (`IOC-CONSENT-001`), credentials added to
  applications (`IOC-SPCRED-001`) and privileged role additions
  (`IOC-ROLEADD-001`). Uses only permissions other sections already request.
  Never included by `-Section All`; `-CompromiseLookbackDays` sets the directory
  audit window. Results are not part of the posture score and appear in their
  own report section and XLSX sheet. See `docs/user/COMPROMISE-HUNT.md`.
- Coverage guard for hunt-style checks (`Common/Get-CollectionCoverage.ps1`): a
  clean result is only reported when everything in scope was examined; a failed
  or partial query yields Unknown with the reason stated, never Pass.

### Changed

- **Posture tiles rebuilt from findings** (#1060): the four fixed tiles under
  the Posture block (Privileged roles, Device compliance, Email authentication,
  External exposure) are replaced by seven risk-ordered areas: Admin
  protection, Sign-in protection, Apps and consent, Email security, External
  access, Devices, and Audit and investigation. Each tile is derived from the
  checks in that area and the collectors that ran, shows "X of Y scored checks
  pass" with its weakest item, and opens All findings filtered to exactly those
  checks (a removable "Area" filter). A tile is green only when every check was
  measured and passed, every section it depends on ran, and every collector
  completed; otherwise it says "Partly measured", "Not measured" or "Not
  collected" and names what is missing. Compromise indicators stay out of this
  row. Design: `docs/specs/2026-11-19-posture-tiles-design.md`.
- **Collection status is one line at the top of the report** (#1065), for
  example "Collection: Incomplete · 4 collectors incomplete · 2 findings
  unavailable", collapsed by default. Expanding it lists incomplete collectors
  with their errors first, then the complete ones in a compact grid.
- **Assessor decisions no longer appear in default reports** (#1066). The card
  shows only in edit mode or when the report carries decisions, and it now sits
  just above All findings instead of at the top.

### Security

- **Spreadsheet formula injection**: tenant-controlled text (group, application,
  policy and rule names) starting with `=` was written to the XLSX as a live
  formula. Every sheet now writes such values as text, and the Jira CSV and the
  in-report roadmap CSV neutralise leading `=`, `+`, `-`, `@`, tab and carriage
  return. Per-collector CSV files in the assessment folder are unchanged and
  should still be treated as untrusted when opened in a spreadsheet.
- **`-EvidencePackage -Redact` included unredacted files**: the HTML report and
  XLSX matrix were copied into "redacted" packages as they were. The data
  embedded in the HTML report is now redacted, the XLSX is left out, and a report
  that cannot be redacted is omitted instead of shipped. Redaction tokens are now
  keyed per package (HMAC-SHA-256, 16 hex characters) so a recipient cannot
  confirm a guessed address by hashing it. Packages created with `-Redact` by
  earlier versions should be treated as unredacted.

### Fixed

- **App sign-in checks read data that does not exist** (#1084). ENTRA-ENTAPP-002
  asked v1.0 `servicePrincipals/{id}?$select=signInActivity`, which returns no
  sign-in data, and ENTRA-ENTAPP-019 read a `lastSignInActivity` property the
  service principal query never fetched, so 019 flagged every Tier 0 app as unused.
  Both now read `/beta/reports/servicePrincipalSignInActivities` once per run
  (AuditLog.Read.All) and report Unknown when that report cannot be read.
- **Failed data requests no longer score as Pass or Fail (#1048).** When the
  Conditional Access or enterprise application collector could not read a data
  source, it carried on with an empty list and the checks scored it: with all
  access denied, enterprise apps reported 23 Pass (including "no third-party apps
  with Tier 0 permissions") and Conditional Access reported a mix of Pass and
  Critical Fail. Those checks now report Unknown with the unreadable source and
  reason under Limitations, checks that would have vanished get an Unknown row,
  and results from sources that were read are kept. Per-item lookup failures
  (group, owner and sign-in activity lookups) no longer count as clean. Collectors
  opt in through the new shared `Register-EvidenceGap` helper.
- **Report numbers that contradicted each other** (#1081, #1082, #1083, #1085).
  The "Critical findings: N open" tile counted passed checks (now only critical
  findings that still need action). The framework donut showed the pass rate over
  pass, fail and warn but captioned it with the total including review and
  not-assessed findings, so "56%" sat above "70 of 168"; the caption now uses the
  same denominator, and the Security Risk view no longer claims to match the
  headline. The overview line counted report sections as "collectors executed"
  and showed the Secure Score snapshot date as the run time. The mailbox tile now
  lists every mailbox type so the parts add up to the total, and the DMARC
  remediation says what to do per domain instead of repeating the issue labels.
- **Every collector failed when `-TenantId` was a GUID** (#1070): the output
  folder is renamed to include the tenant domain after Graph connects, but the
  run kept writing to the old path, so collectors ended with
  `DirectoryNotFoundException` and no results were saved. The run now picks up
  the renamed folder after each connection. Reported by @rp-cloud.
- **User summary `WithMFA` column counted sign-ins, not MFA** (#1071): the
  value was the number of users with a recorded sign-in. The column is now
  named `SignedIn` (empty when sign-in activity is unavailable); MFA
  registration stays in `03-MFA-Report.csv`. Reported by @rp-cloud.
- **Entra collector marked Partial on larger tenants** (#1074): the per-user MFA
  access probe (`ENTRA-PERUSER-001`) asks for one record per page but followed
  every next-page link, so any tenant with more than about 100 users hit the
  page cap. It now reads one page. The SOC 2 alert probes (S-07, S-08) had the
  same problem and now read one page as well. Reported by @rp-cloud.
- **Console showed Unknown, Skipped, Not applicable and Not licensed results with
  the Pass check mark** (#1075). Each status now has its own symbol, an
  unrecognised status never falls back to the Pass mark, and the legend lists
  all nine statuses. Reported by @rp-cloud.
- **`ENTRA-PASSWORD-001` failed domains with no expiry value** (#1076): verified
  domains where Graph returns no `passwordValidityPeriodInDays` (for example
  federated domains) showed Fail with `" days"`. They now show Review with the
  domain's authentication type. Reported by @rp-cloud.
- **Teams checks vanished under certificate (app-only) auth** (#1049): the Teams
  security collector skipped itself and returned nothing, which the run recorded
  as "Complete, 0 items", so all 19 Teams checks disappeared and the External
  access tile could look fully measured. Every Teams check now appears as
  Skipped with the reason (Teams settings need delegated sign-in) and the
  collector is recorded as Partial. A tenant with no Teams licence now gets the
  same checks as Not Licensed instead of nothing.
- **Executive briefing could hide a compromise hit**: a run that found a
  forwarding inbox rule opened with "0% · Findings need attention" and "no
  critical issues open". The briefing now leads with a compromise summary
  (found, incomplete, or clean), says "configuration" on the attention tile,
  shows "no configuration score" instead of a red 0% when nothing was scored,
  and no longer colours the External exposure tile green from data that was
  not collected.
- The report no longer scrolls sideways at about 1024px wide: the Status filter
  group now wraps its chips, and long permission names in the permissions table
  break instead of widening the card.
- Keep guest invitation domain restrictions (`ENTRA-GUEST-004`) in manual Review
  until the domain allow/block list is verified. Inviter permissions and cross-tenant
  application access no longer produce unsupported Pass or Fail results; findings
  retain inviter context, collection limitations, and portal verification steps.
- Install report validation dependencies explicitly in full-suite CI and
  pre-publish jobs so HTML/XLSX fixture checks do not depend on runner caches.
- **Wrong counts when a role or list had exactly one member** (#1072): PowerShell
  unrolls a one-element array returned from an `if` statement, so a single
  Graph result became a bare hashtable and `.Count` returned its number of keys
  (a Global Administrator role with one member showed `TotalCount = 36` in
  `ENTRA-ADMIN-001` and "All 3 GA accounts" in `ENTRA-CLOUDADMIN-001`). All 52
  such assignments across 16 files now wrap the whole `if` in `@( )`. The same
  happens when a function's array result is assigned without `@( )`: one
  break-glass account showed as "excluding 12 break-glass", a service principal
  with one app role could be counted as having excessive permissions, and a
  single drift change was not an array. Those 8 call sites are wrapped too, and
  consistency tests block both patterns. Reported by @rp-cloud.
- **Global Administrator checks ignored role-assignable groups** (#1073):
  `ENTRA-ADMIN-001`, `ENTRA-CLOUDADMIN-001`, `ENTRA-CLOUDADMIN-002` and
  `ENTRA-ADMIN-004` now evaluate the users inside a group that holds the role.
  `ENTRA-ADMIN-004` no longer passes when admins are missing from the MFA
  registration report: it shows Review and names them. It also looks up each
  admin instead of reading the whole registration report, which could hit the
  page cap on large tenants. Reported by @rp-cloud.

## [2.14.0] - 2026-10-18

Advances **Trust at Scale** with Graph-first Exchange/Purview authentication,
fewer repeated permission and user-lookup queries, and clearer assessment reports.
This release raises the supported runtime requirements; review the upgrade notes
before updating from 2.13.0.

### Upgrade notes

- **PowerShell 7.6+ is now required for every assessment**, including Graph-only
  runs. Earlier PowerShell versions cannot load this module (#1029).
- **ExchangeOnlineManagement 3.10.1+ is required for Exchange/Purview sections.**
  Start a fresh PowerShell session and let the assessment authenticate Graph
  before loading EXO. If using `-SkipConnection`, establish that order yourself.
  The assessment preserves other installed module versions (#1029).
- Grant admin consent for **`DeviceManagementServiceConfig.Read.All`** on existing
  assessment app registrations. Reconnect delegated sessions to request the added
  scope; enrollment restrictions and automatic discovery depend on it (#1035).
- Remediation exports now use **Sequence** instead of Horizon. Update downstream
  label matching from `horizon:` to `sequence:` for GitHub suggestions and from
  `horizon-` to `sequence-` for Jira imports. The `now`/`soon`/`later` lane values
  are unchanged (#1036).

### Added

- Optional **`-DisableWAM`** switch for interactive Exchange/Purview authentication
  on hosts affected by WAM broker failures. Graph authentication is unchanged
  (#1029).
- Reproducible EXO/Graph compatibility probe using fresh processes, exact module
  versions, and read-only Graph, Exchange, and Purview reads. Recorded Windows
  validation on 2026-09-28 passed with EXO 3.10.1 using Graph-first certificate authentication
  and interactive authentication with explicit `-DisableWAM`. In those tests,
  EXO-first certificate authentication and default WAM on the host failed;
  Linux/macOS, sovereign clouds, and managed identity were not live-validated
  for this compatibility transition (#1029).
- Per-status domain counts and tooltips explain which findings were skipped,
  could not be collected, were not applicable, or were not licensed. The new
  counters are optional additions to REPORT_DATA 1.0; older data retains the
  generic tooltip, and scoring formulas are unchanged (#1036).

### Changed

- Authenticate Graph before importing ExchangeOnlineManagement, including
  Exchange-only and Purview-only selections. Failed Graph authentication prevents
  dependent connections. Certificate authentication consistently resolves the
  initial tenant domain; interactive authentication uses the account UPN (#1029).
- Batch unique user lookups in admin-role and Conditional Access reports in
  groups of up to 20, with retries for throttled subresponses and explicit
  unresolved evidence (#1029).
- Use one unlimited Send As permission query for tenant-wide multi-mailbox
  scans, retaining targeted fallbacks for missing or ambiguous identities and
  failed bulk responses. Explicit mailbox selections and single-mailbox tenants
  keep targeted queries. Full Access collection remains per mailbox and now
  explicitly requests unlimited results (#1030).
- Clarify assessment scope in HTML reports and compliance guidance: observed
  baseline results and framework mappings support security improvement and audit
  preparation; scores and attestations do not establish overall security,
  compliance, or certification (#1028).
- Align GitHub, Jira, executive-summary, and technical-backlog remediation exports
  with the report's Sequence terminology. Document full report regeneration in
  an ignored preview folder instead of fixed-line HTML splicing (#1036).
- Refresh build/test dependencies (`@babel/core`, jsdom, and source-map-js) and
  GitHub Actions tooling. These development dependencies are not runtime module
  requirements (#1012, #1026, #1027, #1032, #1033, #1034).

### Fixed

- Finalize provenance after service cleanup so the delivered log hash stays valid.
  Progress reports actual returned check counts, and baselines exclude context
  rows with blank check identifiers.
- Bound and wrap wide workbook columns while preserving raw values, color-code
  Sequence and severity by header name, and rename the Roadmap header to Sequence.
- Request the missing Intune service-configuration permission in consent setup,
  the standalone helper, and delegated scopes. Correct the permission guidance
  for enrollment restrictions and automatic discovery checks (#1035).
- Register PSGallery on fresh workflow runners before installing validation
  dependencies (#1024).

### Removed

- Legacy EXO downgrade and DLL-copy repair paths, the EXO 3.7.x ceiling, and the
  PowerShell 7.4 CI lane. The supported baseline is PowerShell 7.6+ with EXO
  3.10.1+ (#1029).

## [2.13.0] - 2026-09-27

Completes the **Sovereign Cloud** milestone. Running M365 Assess against GCC High was verified end-to-end against a real tenant, and the collectors that failed there were corrected at the source: where a working v1.0 API existed it is now used, and where an endpoint genuinely does not exist in the sovereign cloud the dependent checks emit `Skipped` instead of vanishing. A few report bugs surfaced alongside the sovereign work are fixed, and the docs (README, GCC High setup, architecture diagrams) are refreshed. No breaking API changes.

### Added
- Portable certificate-object and certificate-file authentication for Exchange
  Online and Purview on Linux/macOS, with initial-tenant-domain resolution (#1009).
- Separate classification of Microsoft first-party enterprise applications from
  other external applications (#1005).
- Tenant-scoped accepted-risk and manual-attestation sidecars, with evidence,
  ownership, expiry, HTML editing/export/finalization, and repeat-run support.
  Raw observations remain unchanged; decision-only baseline changes are Modified.
- Collection completion and structured evidence in HTML, XLSX and JSON; versioned
  report/bridge/decision schemas and executable React behavior/rendering tests.
- Bounded report source units compiled into the existing single offline bundle.

### Security
- Prevent tenant-controlled report text from escaping inline script data. HTML-safe
  JSON serialization and regression tests cover generated and finalized reports.
  Thanks to CloudNest365 for reporting the issue. Regenerate older HTML reports
  using this release; updating the module does not repair existing report files.

### Fixed
- Recognize enforced/default MFA states and qualifying all-user MFA policy
  coverage for administrators; tolerate Conditional Access policies without
  grant controls (#1003, #1004, #1010).
- Centralize collector setting emission and update the report build to Babel 8
  with a pinned classic JSX runtime (#990, #1007).
- Correct password-settings Graph routing and request the missing access-review and
  Intune security read scopes. Admin-role separation distinguishes principal types,
  includes group members, and keeps failed evidence Unknown. Site-sharing checks
  require manual review because Graph site metadata lacks sharing configuration.
  Collection issue reports now include non-permission request failures.
- Preserve Exchange audit evidence before the orchestrator switches to Purview.
  Partial collectors remain visible in reports and are no longer counted as complete
  in the console summary. Graph failures log endpoint, page, HTTP status and error code.
- Review findings no longer count as ready evidence. Framework percentages use
  assessed findings and avoid audit-ready claims based on a pass percentage.
- Security Defaults alternatives require review of effective CA scope; compliant
  device OR MFA and excluded/conditional policy scope cannot prove mandatory MFA.
- Unified audit ingestion is read from the identified Exchange Online connection;
  unavailable evidence and failed Purview checks remain visible as Unknown.
- Collectors use shared Graph pagination and transient retries. Page caps and
  malformed/failed collection pages terminate instead of returning partial data.
- Scheduled CI runs the substantive suites, and report/build inputs trigger CI.
- **PIM role-policy checks now use the v1.0 API in GCC High (#978)**: the previous `/beta/policies/roleManagementPolicies` call returned `400 MissingProvider` in GCC High. The collector now queries `/v1.0/policies/roleManagementPolicyAssignments` filtered by `roleDefinitionId` with `$expand=policy($expand=rules)`, returning real Pass/Fail. Verified live on GCC High.
- **Power BI connects in GCC High (#943)**: `Connect-PowerBIServiceAccount` is now called with `-Environment USGovHigh` (mapped from `-M365Environment`), and `M365Environment` is threaded into the isolated Power BI child process so the routing actually takes effect across the process boundary. This clears the WAM `IncorrectConfiguration` / redirect-URI error with no Azure portal change. Verified live (12 items collected).
- **Forms and Teams sovereign-cloud gaps emit `Skipped` instead of disappearing (#941, #940)**: the Forms settings endpoint and the two beta Teams endpoints (`teamsClientConfiguration`, `teamsMeetingPolicy`) have no v1.0 equivalent and return `400` in GCC High. Their dependent checks (1 Forms + 6 Teams external/client + 9 Teams meeting-policy) now emit `Skipped` with a clear "not available in this cloud" message and appear in the report's not-assessed group.
- **Teams license gate recognizes sovereign service plans (#940)**: the gate previously checked the commercial `TEAMS1` plan plus a GUID that is actually `WHITEBOARD_PLAN3`, so Teams checks were silently skipped on every government tenant. It now matches `TEAMS_GOV`, `TEAMS_AR_GCCHIGH`, and `TEAMS_AR_DOD` (verified against Microsoft's licensing reference).
- **Compliance licensing overlay uses real service-plan names (#980)**: `COMPLIANCE-DLP-002`, `COMPLIANCE-LABELS-002`, and `COMPLIANCE-COMMS-001` were gated on a SKU id, a nonexistent plan name, and a retired plan name, so they false-skipped (DLP-002 on every cloud). The overlay now also accepts `COMMUNICATIONS_DLP`, `RMS_S_PREMIUM2`/`MIP_S_CLP2`, and `MICROSOFT_COMMUNICATION_COMPLIANCE`.
- **Hardcoded `graph.microsoft.com` URIs replaced with relative paths (#945)** so requests route to `graph.microsoft.us` in sovereign clouds.
- **Secure Score confirmed working in GCC High (#939)** on v2.12.0+; no graceful-degradation change was needed.
- **Posture score card no longer renders `NaN` (#967)**: `Posture()` guards `score` and the peer-average with `Number.isFinite` and shows an "unavailable" message when Secure Score data is absent.
- **Removed the no-op License-Adjusted scoring tab (#966)**: it was dead code (its `NotLicensed` filter never differed from Security Risk) and always showed an identical number. Redesign tracked in #976.
- **"Critical exposure" report section revived (#968)**: the curated critical-exposure analysis (privileged account exposure, Conditional Access exclusions, dangerous Graph permissions, audit-trail gaps) had been silently dead since the registry was re-prefixed - its React component was never mounted and its filter matched a `'Stryker Readiness'` domain the pipeline never produces. It now renders from a `criticalExposure` flag on each finding, mounts after the Overview, and gains a Sidebar nav entry. The "Stryker" codename is dropped in favor of plain "Critical exposure"; the flag accepts both the legacy and renamed collector ids so the upstream CheckID rename syncs with no report change.
- **HIPAA framework coverage matched nothing (#918 review)**: `hipaa.json` criteria keys carried a section sign (`§164.306`) that never matched the registry's bare controlIds (`164.306`), so every HIPAA finding fell through as uncovered. Keys are now bare CFR numbers and the file is fully ASCII.

### Documentation
- **GCC High setup guide (#944)**: new `docs/user/GCC-HIGH-SETUP.md` covering app registration at `portal.azure.us`, consent, Power BI routing, and the known sovereign gaps; the sovereign-cloud support matrix is refreshed to the verified state.
- **README trimmed to a landing page (#923)**: 479 to 126 lines; the section catalogue, full parameter reference, connection profiles, module management, and standalone-script usage moved to `docs/user/RUN.md`, and the stale "What's New" block is replaced with a CHANGELOG link.
- **Architecture diagrams refreshed (#918)**: the four Mermaid diagrams in `docs/diagrams/` are corrected to the current code (check count 292, 15 frameworks, `SPO-*` prefix, dead ScubaGear references pruned) with the baseline/drift and local-extension-preservation flows added.

## [2.12.0] - 2026-06-12

Completes the **Report Clarity & Executive Briefing** milestone and advances **Trust at Scale**. The report now opens with a decision-maker Executive Briefing, summary visuals speak plain English, the shipped registry is partitioned to what the tool actually assesses (with CI-enforced generated statistics), every check carries an explicit severity rating, large tenants get complete Graph collections via pagination/throttling retry, and EXO 3.8+ installs no longer have to be uninstalled to run an assessment. No breaking API changes.

### Added
- **`Invoke-SafeGraphRequest` — Graph pagination + throttling retry (#952)** — new shared helper in `Common/` that follows `@odata.nextLink` until collections are exhausted (bounded by a page cap that warns instead of truncating silently) and retries 429/503/504 responses with Retry-After-aware exponential backoff. First migrations: `Get-EntAppSecurityConfig` (replaces five hand-rolled pagination loops), the Stryker risky-apps query, and the Conditional Access policy fetch — tenants beyond one Graph page of apps/service principals/grants/policies now get complete results. Remaining call sites migrate incrementally under #952.
- **Executive Briefing first screen (#963)**: the report now opens with a compliance-led briefing built for decision-makers. A verdict card answers "are we compliant?" for the headline framework (readiness label, donut, plain-English coverage sentence with a quick-win projection, framework switcher chips), three stat tiles cover actionable criticals / quick wins / Microsoft Secure Score (demoted from hero), and a "What to do first" list deep-links the top Now-lane actions into the findings table. No CheckIDs, status vocabulary, or unexpanded acronyms appear on this screen. The old critical banner is superseded by the "Needs attention now" tile.
- **`-HeadlineFramework` parameter (#963)**: sets which framework(s) headline the Executive Briefing (tab-completes from `controls/frameworks/*.json`; unknown ids fail fast with the valid list). Defaults to CIS Microsoft 365. The FrameworkQuilt opens on the same headline framework so both sections tell one story. `REPORT_DATA` gains `headlineFrameworks` and `assessedAt`.
- **Generated registry statistics with CI drift gate** — public check counts and framework coverage numbers are now generated from `controls/registry.json` by `scripts/Build-RegistryStats.ps1` into marker blocks in README.md, `controls/README.md`, and `docs/user/COMPLIANCE.md`, plus a new fully-generated `docs/reference/COVERAGE.md` (per-framework mapping coverage, CISA SCuBA product-pillar coverage, per-collector counts, severity-rating and learn-more completeness). A new "Registry stats in sync" CI quality gate runs the script with `-Check` and fails any PR that changes registry data without regenerating the docs — hand-typed check counts can no longer drift from the shipped registry.

### Changed
- **EXO 3.8.0+ no longer needs to be uninstalled — side-by-side version pinning (#231)** — the module helper previously force-uninstalled ALL ExchangeOnlineManagement versions before installing 3.7.1, breaking other tooling that needs newer EXO. Now: if any compatible (< 3.8.0) version is installed alongside a newer one, the gate passes and `Connect-Service` pins the session import to it (`Import-Module -RequiredVersion`); when no compatible version exists, the repair installs 3.7.1 **side-by-side** without touching newer versions. The upstream MSAL conflict (msgraph-sdk-powershell#3576) remains unfixed as of EXO 3.10.0, so the < 3.8.0 session requirement itself is unchanged.
- **All 292 checks now carry explicit severity ratings (#956)** — the 86 checks that silently displayed the `Medium` fallback are now rated in `risk-severity.json`, seeded from the upstream CheckID `impactRating.severity` (38 High, 42 Medium, 2 Critical, 2 Low, 2 Info) and marked as seeded for future M365-context curation; the curated-vs-seeded rubric is documented in `controls/README.md`. **`-QuickScan` selects ~40 more checks** than before (the seeded Critical/High additions) — runtime grows accordingly. COVERAGE.md now reports severity completeness at 292 of 292.
- **Report clarity pass (#962)**: summary visuals now group Skipped/Unknown/NotApplicable/NotLicensed as one muted "Not assessed" bucket (donut, framework bars, domain cards, conditional KPI tile); the findings table, filter chips, and appendix keep the full nine-status vocabulary. CheckID column ships hidden by default (re-enable via Columns). New "How to read this table" legend with one-sentence tooltips on every status badge. Number formats standardized to "N of M". Jargon sweep: PIM/SPF/DKIM/DMARC expanded on first use, plain-language scoring blurbs, "Targeted" eyebrow renamed "Critical exposure".
- **Registry partitioned to M365 collector scope** — `controls/registry.json` previously carried the entire upstream CheckID registry, including 814 Windows-endpoint (`WIN-*`) and Azure-subscription (`AZ-*`) checks that no collector in this module can emit. The registry is now filtered to the 15 M365 collector families declared in the new `controls/sync-scope.json` (292 checks, including the 5 local extensions), shrinking the shipped registry from ~7.0 MB to ~3.0 MB and making every check count and framework statistic reflect what the tool actually assesses. The `sync-checkid` workflow applies the same partition on every upstream sync; out-of-scope content remains available in the upstream CheckID release. `Import-ControlRegistry` enforces the scope at load time as defense-in-depth and warns if an unpartitioned registry is detected.
- **Registry entries now expose `severityRated`** — `Import-ControlRegistry` marks whether a check's `riskSeverity` came from an explicit rating in `risk-severity.json` (`$true`) or is the `Medium` fallback (`$false`), so downstream consumers can distinguish rated findings from defaulted ones. Display behavior is unchanged; 206 of 292 checks currently carry explicit ratings.

### Fixed
- **NaN counts for not-assessed statuses in framework math (#962)**: `buildFrameworkData` incremented count keys it never initialised for the four exotic statuses, producing `NaN` and a silent donut gap. Counting now routes through one `summaryBucket()` helper.
- **Mismatched denominators in two KPI hints (#962)**: the Fails KPI hint said "of all checks" and the SharePoint pass-rate hint counted unscored checks, while their bars used the scored-check denominator. Both now say "of N scored checks".
- **Framework group keys rendered as raw codes in the framework breakdown (#948)** — several framework group maps were missing labels for groups the registry maps checks into, so those groups displayed the bare section number/prefix as the group name: `cis-m365-v6.json` sections `4` (Intune) and `9` (Fabric / Power BI), `cisa-scuba.json` service `MS.INTUNE`, `hipaa.json` the ten Breach Notification + Privacy Rule sections added by the CheckID v3.4.0 sync (#912), and `iso-27002.json` groups `9`/`10` (ISO 27001 management-clause ids that leak in via the upstream 27001/27002 mapping conflation, #871 — labels mirror `iso-27001.json` and can be dropped when upstream diverges the mappings). A new regression test cross-checks every group key derivable from registry controlIds against each framework's group map so a registry sync can no longer reintroduce unlabeled groups silently.
- **Stale check counts in docs** — `docs/user/COMPLIANCE.md` cited three conflicting registry sizes (294, 1106, and 270); all now state the real M365-scoped count (292). The Metadata-Consistency test that guards the COMPLIANCE.md count pointed at a file location retired in the #906 docs consolidation and silently skipped; it now checks `docs/user/COMPLIANCE.md` and actually enforces the count. The registry-integrity suite gained a test that fails if an unpartitioned registry is ever committed, and the valid-collector test now derives its allowlist from `controls/sync-scope.json` instead of a hardcoded copy.

## [2.11.0] - 2026-05-01

The **Data Quality & Accuracy** milestone — 29 of 30 issues closed (#871 stays blocked on upstream CheckID/SCF). No breaking API changes. Ships several new findings-table capabilities, three research/spec decision artifacts, a misleading-check fix (SSPR semantic mismatch), and the CheckID v3.4.0 registry refresh.

### Added
- **Sequence column + filter chips on findings table (#898)** — the Now/Next/Later/Done lane is now visible as a colour-coded pill column in the findings table, with filter chips above the table that slice to a single lane. Makes the table self-sufficient for "show me my Now lane" workflows that previously required the Roadmap section.
- **Copy-finding-as-markdown button (#901)** — per-row Copy button serializes the finding (title, status, recommendation, remediation) to a markdown summary on the clipboard. Designed for fast handoff into tickets or email.
- **Truncated check-id with hover-tooltip in finding-detail (#900)** — long `controlId` values now ellipsis-truncate with the full value available on hover via `title` attribute, tightening the layout without losing information.
- **REPORT-USER-GUIDE.md (#897, #904)** — comprehensive walkthrough of the HTML report's interactive features: edit mode, finalize, hide blocks, framework quilt, roadmap lanes, and theme switcher. The missing user-facing companion to `REPORT-INTERNALS.md`.
- **Roadmap-vs-findings-table hybrid decision (#899)** — `docs/research/roadmap-vs-findings-table.md` sets the v3.0 trajectory: Roadmap stays as a presentation-mode view, interactive capabilities migrate into the findings table, Roadmap goes view-only at v3.0.
- **Owner / Ticket Phase 5 spec (#903)** — `docs/specs/2026-04-30-owner-ticket-interaction.md` locks down v1/v2 split for the 7 open design questions blocking #863 Phase 5 (free-form owner, single-owner-per-finding, ticket status as free-form dropdown, inline overlay edit, hide on Pass, persistence-on-hide, schemaVersion: 2).
- **Remediation-path rot decision (#879)** — `docs/research/remediation-path-rot-decision.md` chooses Option A: prefer Microsoft Learn URLs over hardcoded admin-center breadcrumb paths as the primary remediation surface. Implementation phases tracked separately.

### Changed
- **CheckID v3.4.0 registry sync (#912)** — 200+ control updates, expanded HIPAA coverage to all three Subparts (C Security, D Breach Notification, E Privacy Rule). Local framework taxonomy declarations restored after the sync stripped them; #914 tracks making the sync script preserve them going forward.
- **Aggressive docs consolidation (#905, #906, #907, #910)** — folder restructure + 19 stub redirects from the v2.10.x docs cleanup, plus a full module install matrix added to QUICKSTART covering all required Microsoft Graph submodules + EXO + SPO + Teams + PnP per OS.
- **Microsoft Secure Score panel disclaimer** — small italic note at the foot of the score card explaining that Microsoft refreshes the score on a delay (up to 24 hours) and that the value shown reflects Microsoft's last published value at assessment time, not the live tenant state. Surfaced during v2.11.0 live-test as a credibility / expectation-setting gap.

### Fixed
- **ENTRA-SSPR-001 collector measured the wrong setting (#878)** — was reading `/policies/authenticationMethodsPolicy.registrationEnforcement.authenticationMethodsRegistrationCampaign` (the MFA Registration Campaign) and labeling it as SSPR enablement. The legacy "Self service password reset enabled" (None / Selected / All) toggle is not exposed by Microsoft Graph as of the 2026-04 audit. Collector now emits `Status=Review` with a manual-verify instruction pointing at the current Entra admin center path and the canonical MS Learn enablement walkthrough. Setting name realigned to the upstream registry entry. Filed CheckID upstream issue (Galvnyz/CheckID#399) for the registry's stale `remediation.portal.path` and missing manual-only signal.
- **Quality Gates "Permissions matrix in sync" gate (#911)** — `docs/PERMISSIONS.md` was moved to `docs/reference/PERMISSIONS.md` in #906 but `scripts/Build-PermissionsMatrix.ps1`'s default `-OutputPath` was not updated; CI's `-Check` step started failing on every PR. Updated default + regenerated the doc.

## [2.10.1] - 2026-04-30

Patch release. Four collector data-quality bugs surfaced during v2.10.0 live-test, plus the #845 taxonomy closeout. No breaking API changes. Sets the stage for v2.11.0 — Data Quality & Accuracy milestone, which covers the broader collector audit work surfaced this sprint (#878 SSPR semantic mismatch, #879 remediation-path rot, #886 PIM logic bug, #888 break-glass duplication, #884 Review/Unknown/Skipped audit).

### Fixed
- **ENTRA-ENTAPP-020 false-positives Microsoft Graph PowerShell SDK (#880)** — the Microsoft first-party allowlist filtered SPs by a single owner-tenant GUID; Microsoft actually publishes first-party apps from at least 4 tenants. Empirical observation surfaced both Microsoft Corp (`72f988bf...`) and the dedicated Graph Command Line Tools tenant (`cdc5aeea-15c5-4db6-b079-fcadd2505dc2`) as sources missing from the allowlist. Now covers all 4 known owner tenants. Long-term hardening (AppId-based allowlist) tracked in #887
- **ENTRA-PIM-* false-negatives on E5 Developer + other E5 variants (#881)** — license detection matched against a hardcoded list of 4 SkuIds, missing Developer Pack, education tiers, government tiers, and partner SKUs. Switched to detection by `AAD_PREMIUM_P2` service plan ID (`eec0eb4f-6444-4f95-aba0-50c24d67f998`), which all P2-bundling SKUs resolve to. Same pattern `Get-TeamsSecurityConfig.ps1` already uses for Teams licensing
- **ENTRA-ADMIN-003 break-glass detail hides matched UPNs in Review state (#882)** — listed account names in the Pass branch but dropped them in the Review branch, the more important branch for the user. Both branches now list matched UPNs + `[DISABLED]` tag, with displayName fallback when UPN is null
- **SPO-AUTH-001 always returned "Not available via API" Review (#883)** — `Get-SharePointSecurityConfig.ps1` read `$spoSettings['legacyAuthProtocolsEnabled']` but Graph v1.0 `sharepointSettings` exposes the property as `isLegacyAuthProtocolsEnabled` (boolean properties on this resource use the `is-` prefix). Wrong key returned `$null` in every tenant; the check now correctly reports Pass/Fail
- **MITRE / STIG taxonomy decision documented + regression-guarded (#845, shipped via #877)** — every framework JSON in `controls/frameworks/` now declares either native taxonomy (`groupBy` + groups map) OR an explicit fallback decision (`taxonomyDecision: "domain-fallback"` + `taxonomyReason`). New Pester regression in `tests/Behavior/Framework-Taxonomy.Tests.ps1` enforces it. 13 frameworks have native taxonomy; MITRE ATT&CK + STIG declared deliberate domain-fallback (technique IDs / opaque rule IDs don't carry tactic / category metadata)

## [2.10.0] - 2026-04-29

The **Polish & Audits** milestone — 10 of 10 issues closed. Three audit-flavored research artifacts (ISO 27001/27002, CIS M365 v6.0.1, per-control narrative content) plus the long-standing SharePoint prefix-bug in the report's "Why It Matters" renderer. No breaking API changes.

### Added
- **Per-prefix narrative content for the finding-detail "Why It Matters" callout (#854)** — expanded coverage from ~22 to ~70 prefix families across SPO / EXO / DNS / DEFENDER / ENTRA / CA / INTUNE / COMPLIANCE / TEAMS / POWERBI / PBI / FORMS. Order preserves more-specific-first (e.g., `EXO-FORWARD` before generic `EXO-`). New `docs/research/narrative-content-sources.md` captures source-authority by family (Microsoft Learn, CIS M365 v6.0.1, NIST 800-63B / 800-53 r5, CISA, M3AAWG, FBI IC3, MITRE ATT&CK). Per-checkId refinement + architectural move to `controls/narrative-overlay.json` deferred to follow-up
- **ISO 27001 vs 27002 mapping audit (#858)** — new `docs/research/iso-27001-vs-27002-audit.md` documents the upstream SCF conflation (1020 / 1020 identical mappings) and recommends the upstream-fix path. New `iso-27002.json` framework definition (was missing — registry tagged checks with `iso-27002` but no framework JSON existed). New `tests/Behavior/Iso-27001-27002-Mapping-Audit.Tests.ps1` with skip-until-upstream divergence assertion + always-runs informational stats. Follow-up tracker #871 monitors when upstream lands
- **CIS M365 v6.0.1 mapping audit (#848)** — new `docs/research/cis-m365-v6-audit.md` catalogs section-9 POWERBI-/PBI- merge-artifact duplicates (11/11 clusters all parallel pairs — every Power BI / Fabric check ships twice and inflates coverage counts) + section-4 EXO-* labeling anomaly (4/6 checks are EXO despite section being named "Microsoft Intune"). New `tests/Behavior/Cis-M365-v6-Mapping-Audit.Tests.ps1` with skip-until-upstream regressions on both anomalies + informational stats

### Fixed
- **SPO- / SHAREPOINT- prefix matching bug in `whyItMatters()` (#854)** — the chain checked `startsWith('SHAREPOINT-')` but the registry uses `SPO-`. **Every SharePoint finding was hitting the generic fallback** since SPO content was added. Now matches correctly with sub-prefix specificity (SHARING/B2B, SITE/ACCESS, SCRIPT/SWAY, SYNC/OD, MALWARE/VERSIONING/LOOP/AUTH/SESSION) plus legacy SHAREPOINT-/20B- catches retained for compatibility

## [2.9.3] - 2026-04-28

Big patch release covering the v2.7.0 — Deep UX milestone closeout plus the v2.10.0 — Polish & Audits UX work to date. Despite "patch" in the version label, this release ships a substantial new framework-coverage UX (per a Claude Design handoff) and several new capabilities — but no breaking API changes. The 3 remaining audit-flavored items (CIS mapping integrity, ISO 27001/27002, per-control narrative content) ship in v2.10.0 proper.

### Added
- **Artifact provenance + chain-of-custody (#867)** — every audience-facing output now carries the M365-Assess version + generated-at timestamp. New `_Assessment-Provenance.json` at the assessment root captures toolName / toolVersion / registryDataVersion / tenant info / sectionsRun + a `outputArtifacts` array with **SHA-256 hashes** of every other file in the folder. The XLSX Compliance Matrix sheet's Title row, the `_Assessment-Summary_*.csv` comment header, and the `_PermissionDeficits.json` payload all gained a version field too. Per-section CSVs intentionally unchanged
- **FrameworkQuilt redesign — adaptive single/multi layout (#751, #855)** — One unified component branches on framework count: 0 → empty state, 1 → single-framework focus surface (donut score + family chart + primary CTA), 2+ → sortable comparison table + coverage chart + drill-down. Implements the Direction-Merged design from `docs/design/framework-redesign/`. New components: `ScoreDonut` (animated SVG ring), `FwManageButton` (real form-control dropdown replacing the chip-shaped picker), `CompareTableM` (sortable), `CoverageChart` (sorted bar with position markers), `FamilyChartM` (clickable family rows), `FilterBanner` (action feedback with single Clear-all), `ProfileChipsM` (level chips promoted out of the buried expanded panel), `GapsCTA` (real primary action button)
- **HideableBlock for any card or section (#712)** — extends edit-mode finding-row hide to ANY card/section. New generic `<HideableBlock hideKey>` wrapper with hover ✕ overlay and ↩ Restore. Persists into REPORT_OVERRIDES on Finalize. v1 wraps 15 elements (Score card, 4 KPIs, 3 roadmap lanes, 7 appendix sub-cards)
- **Native taxonomy for 4 more frameworks (#845 partial)** — HIPAA (6 safeguards via 164.X), SOC 2 TSC (5 criteria), Essential Eight (8 strategies), CISA SCUBA (6 services). Brings native-taxonomy coverage to 12 of 14 supported frameworks. MITRE ATT&CK + STIG documented as deliberate domain fallback
- **Findings table columns resizable + sortable (#846)** — drag handle on the right edge of every header (8px hot zone, 60px min-width, fr columns snap to px on first drag). Click sortable headers (Status / Finding / Domain / CheckID / Severity) to cycle none → asc → desc → none. Status sorts by enum order so Fail comes first. Both persist per-tenant in localStorage
- **`-BaselineLabel` parameter** — already present from v2.9.2, no change here
- **Design handoff package (#856)** — `docs/design/framework-redesign/` committed as the source of truth for the redesign spec
- **`docs/LEVELS.md` (#844)** — semantic reference for level/profile chips. Locks down the per-check trust-the-registry model and rejects synthetic inheritance in code

### Changed
- **FilterBar consolidation (#847)** — collapsed from 5 stacked rows to a single flowing row with vertical dividers between groups (STATUS / SEVERITY / FRAMEWORK / DOMAIN / LEVEL). Groups break as units when the viewport is narrower; chips inside a group never break across a separator. Density-aware compact mode (existing `[data-density="compact"]` selector) halves vertical padding. FilterBar height drops from ~250px to ≤120px on a 1440px viewport
- **CIS M365 v6 sections complete** — added the missing `4: Microsoft Intune` and `9: Microsoft Fabric` to the framework JSON so the family breakdown no longer shows `(unmapped)` rows for those sections
- **Topbar text-size control split into A− / A+ (#852)** — replaced the single A/A+/A++ cycling button with two adjacent buttons that step one position each direction and disable at the boundaries. Tooltips show direction + current size. Persistence (`m365-text-scale` localStorage key) unchanged

### Fixed
- **Appendix Email-authentication card SPF/DKIM predicates (#860)** — the appendix used `r.SPF === 'Pass'` and `r.DKIMStatus === 'Pass'` to count passing domains, but the data fields contain raw SPF records and `OK`/`Not configured` for DKIMStatus. The card always reported `0/N passing` even when the top-of-report DNS panel showed correct counts. Aligned predicates with `DnsAuthPanel`
- **Finding-detail Current value outline now reflects status (refs #674)** — was always red regardless of status, so a Pass finding's Current value visually read as failing. Now color-coded per tier: Pass green / Fail red / Warning amber / Review accent / Info muted. Recommended outline unchanged (always green — it's the target state)
- **Level chip text "L2 ⊇ L3" was backwards (#844)** — already removed in #855's framework redesign; audit confirms no remaining text states it. `docs/LEVELS.md` enshrines the corrected semantic

## [2.9.2] - 2026-04-27

Polish release: HTML report layout cleanup, XLSX matrix readability, and a `-SaveBaseline` UX papercut. One **breaking change** to a parameter type (see Changed).

### Added
- **ScoringViews section header (#835)** — the scoring-tabs panel now has a proper `01c · Scoring` eyebrow + `Posture views by audience` h2 above it (was a "naked" tab strip with no section context). Big % number is color-coded by tier: ≥80 green, 60–79 amber, <60 red, using the theme-safe `--success-text` / `--warn-text` / `--danger-text` palette across all 4 themes. New `<section id="scoring">` anchor enables sidebar deep-linking
- **`-BaselineLabel` parameter on `Invoke-M365Assessment` (#809)** — optional custom label paired with the new switch-form `-SaveBaseline`. Pre-existing `auto-<timestamp>` naming via `-AutoBaseline` is unchanged

### Changed
- **`-SaveBaseline` is now a `[switch]` (BREAKING, #809)** — `-SaveBaseline 'mylabel'` no longer works; migrate to `-SaveBaseline -BaselineLabel 'mylabel'`. The bare `-SaveBaseline` form now auto-labels as `manual-<timestamp>`. Why the breaking shape: PowerShell parameter binding does not allow a single non-switch parameter to accept BOTH the bare flag form AND a string-value form; the two-parameter shape is the only PowerShell-legal way to honor the bare-`-SaveBaseline` request
- **Compliance Matrix XLSX `Horizon` column renamed to `Sequence` (#840)** — Pass-status rows now show `Done` (was empty) with green color-coding matching the Pass status cell. Source data unchanged so the Remediation Roadmap sheet still excludes Pass rows correctly
- **Permissions panel moved from top-of-report to Appendix (#834)** — was wedged between the Domain rollup and findings table; now renders as a card alongside Tenant / MFA / CA in `Appendix · tenant`. The `id="permissions"` deep-link anchor is preserved
- **Sidebar Domains demoted from top-level group to collapsible sub-tree under Findings & Action (#836)** — the per-domain entries are filter shortcuts into the findings table, not separate destinations, so they read more truthfully nested under FINDINGS & ACTION. `Domain posture` link under EXECUTIVE (separate destination) is preserved

### Fixed
- **FilterBar sticky pin no longer follows the user past the findings section (#838)** — `.filter-bar-active`'s `position: sticky` was scoped to the App's main scroll container and stayed pinned through Roadmap, the Permissions card, and Tenant Appendix. Now gates the sticky class on the App's existing scrollspy signal (`active === 'findings'`) so the bar releases when the user scrolls past the table. Reuses the IntersectionObserver already driving sidebar highlighting; no new event listeners

## [2.9.1] - 2026-04-26

Hotfix to v2.9.0. Caught by live-tenant validation post-tag — the underlying lesson is also addressed by a new `.claude/rules/releases.md` rule requiring live verification before any future tag/publish.

### Fixed
- **HTML report rendered as a blank black screen** when `window.REPORT_DATA.permissions.sections.<X>.required` came back empty. `ConvertTo-Json` round-trips empty arrays as `null` and single-element arrays as bare scalars; the new `PermissionsPanel` React component (#812 / v2.9.0) called `.join()` on the field directly. Empty `required: []` for sections like `Email` (which uses EXO, not Graph) became `null`, the call threw, and React unmounted the entire app tree. Fixed by routing all three array fields (`required`, `missing`, top-level `missing`) through an `asArray` coercion helper inside the component
- **HTML report generation silently failed when `-AutoBaseline` was supplied.** PowerShell's parser interpreted `New-Object -TypeName System.Collections.Generic.Dictionary[string, System.IO.DirectoryInfo]` (introduced in C1 #780 / v2.9.0) as an array literal — the comma between the two type parameters became the array operator, producing `Cannot convert 'System.Object[]' to the type 'System.String' required by parameter 'TypeName'` at runtime. Switched to `::new()` which parses the type literal unambiguously. Added the previously-missing `tests/Common/Get-BaselineTrend.Tests.ps1` regression suite — the bug slipped through because the function had zero Pester coverage and the runtime parse only fails inside the `Build-ReportData` -> `Build-SectionHtml` -> `Get-BaselineTrend` call stack
- **Report-generation failures no longer get swallowed silently.** The `catch` block in `Invoke-M365Assessment.ps1` now also calls `Write-Warning` and points at the log file path, instead of writing only to the assessment log. A consultant running a 5-minute assessment shouldn't have to grep the log to discover the report didn't generate

## [2.9.0] - 2026-04-26

The **Trust Hardening** release. Surfaced by an external review on 2026-04-25; closed all 30+ child issues + the parent epic (#766) over Sprints 1-9.

### Added
- **Standardized evidence schema (D1 #785)** -- 8 optional fields on `Add-SecuritySetting` (`ObservedValue`, `ExpectedValue`, `EvidenceSource`, `EvidenceTimestamp`, `CollectionMethod`, `PermissionRequired`, `Confidence`, `Limitations`). Promotes the report appendix from a raw-JSON blob to a structured `EvidenceTable` React component. New "Evidence Details" sheet in the XLSX matrix. 5-collector proof-of-pattern migration. New `docs/EVIDENCE-MODEL.md` field reference + migration cookbook
- **Sanitized evidence package (D4 #788)** -- new `-EvidencePackage` and `-Redact` switches on `Invoke-M365Assessment`. Bundles HTML + XLSX + structured findings + permissions summary + run metadata + SHA-256 manifest as a ZIP suitable for auditor handoff. Deterministic SHA-256-truncated hash tokens replace UPNs (`<user-a3f81b29>`), IPs, GUIDs, tenant display name -- same input always produces the same token across the package, preserving join keys for cross-finding correlation. New `docs/EVIDENCE-PACKAGE.md`
- **License-adjusted scoring views (D2 #786)** -- 6-tab toggle on the executive-summary panel. Headline strict-rule Pass% in the score card stays invariant; tabs are exploration tools for different audiences (CISO / audit lead / account exec / MSP technician / sales engineer / auditor). New `docs/SCORING.md` documents per-view denominators
- **Remediation export formats (D3 #787)** -- new public `Export-M365Remediation` cmdlet writes GitHub Issues markdown (one .md per finding + bulk `create-issues.sh` helper), executive-summary markdown, Jira CSV, and a technical-backlog markdown table. Reads existing assessment artifacts; does NOT re-run the assessment. Sample outputs in `docs/samples/remediation-exports/`
- **Behavioral test suite (C5 #784)** -- 29 Pester tests in `tests/Behavior/` covering permission-map consistency, status normalization, check-ID uniqueness, report-math denominator, baseline drift, QuickScan filter, cloud env mapping, module compatibility downgrade, evidence schema regression guard, wrapper-deprecation guard
- **Linux/macOS cross-platform smoke lane (B6 #777)** -- new advisory CI job. Catches platform-shaped bugs (path separators, Linux case-sensitivity, line endings) without paying the heavy install cost of the full Microsoft.Graph SDK on each runner
- **Mocked Graph/EXO fixture infrastructure (D5 partial #789, #822)** -- `tests/Fixtures/{Graph,Exchange,Intune,Reports}/` with JSON snapshots; per-collector fixture-driven test pattern. Infrastructure-only ship; per-collector migration deferred to future minor releases
- **HTML Permissions panel (#812 B2 followup)** -- `Test-GraphPermissions` writes `_PermissionDeficits.json`; `Build-ReportData` surfaces it; new React `PermissionsPanel` component renders a per-section deficit table. Also populates the previously-stub `permissions-summary.json` in evidence packages
- **Release-candidate workflow (#722)** -- pushes to a `release-candidate` branch auto-tag `vX.Y.Z-rc.N` (auto-incrementing). Existing `release.yml` machinery handles them as GH pre-releases (PSGallery publish skipped for `-` tags)
- **Sovereign cloud support matrix (C2 #781)** -- new `docs/SOVEREIGN-CLOUDS.md`
- **React provenance + license attribution (C4 #783)** -- new `docs/REPORT-FRONTEND.md`; `npm audit --audit-level=high` advisory CI step; committed `THIRD-PARTY-LICENSES.md`
- **Data Handling deep dive (A4 #770, F2 #792)** -- new `docs/DATA-HANDLING.md`; pointers from README and `SECURITY.md`
- **REPORT_DATA schema reference (F5 #794)** -- new `docs/REPORT-SCHEMA.md`
- **Contributor guides (F6 #795, F7 #796)** -- new `docs/TESTING.md` + new `docs/RELEASE-PROCESS.md`
- **Baseline storage normalized to tenant GUID (C1 #780)** -- baseline folders keyed by tenant GUID rather than mixed display name / domain prefix. Read-fallback preserves legacy folders during migration
- **Trust-hardening label set** in the GH issue vocabulary

### Changed
- **Wrapper API surface (C3 #782)** -- 13 legacy `Get-M365*SecurityConfig` / `*RetentionConfig` wrappers now emit a once-per-session `Write-Warning` deprecation notice naming v3.0.0 as the removal target and pointing to the `Invoke-M365Assessment -Section <name>` replacement. Wrappers stay exported in v2.9.x; full removal ships in v3.0.0
- **CI quality gates (B5 #776)** trigger on doc edits that gate version consistency (`README.md`, `CHANGELOG.md`, `docs/**`, etc.) via a lighter docs-gates job
- **Connection profile path (B1 #772)** -- moved out of module root to a per-user app-data path with read-fallback for legacy locations
- **First-class data-state rendering (B8 #779)** -- `NotApplicable`, `NotLicensed`, `Skipped`, `Unknown` get explicit treatment + counts in HTML report, XLSX matrix, executive summary, framework totals, remediation roadmap, drift comparison
- **App-only Graph permission validation (B2 #773)** -- queries the running SP's app-role assignments against required roles per selected `-Section`; emits per-section deficits in console + structured `_PermissionDeficits.json`
- **Status taxonomy (B3 #774)** -- `Add-SecuritySetting` ValidateSet now includes `NotApplicable` and `NotLicensed`
- **Generated permissions matrix (B7 #778)** -- `docs/PERMISSIONS.md` is now generated from `AssessmentMaps.ps1` + `PermissionDefinitions.ps1`. CI step fails any PR that modifies the source maps without regenerating the doc

### Fixed
- README "What's New" header was stale (A1 #767)
- Stale `.m365assess.json` validation note: confirmed already in `.gitignore` (A3 #769; closed-on-arrival)

### Notes
- **PowerShell `[ValidateRange]` rejects `$null` even on `[Nullable[double]]` params**, so the `Confidence` field's range check is implemented inside the helper body rather than via decorator
- **Redaction-order subtlety**: email/UPN redaction runs before tenant-name redaction. Reversing the order would partially-redact `admin@contoso.com` to `admin@<tenant>.com` and leave the address undetectable by later regexes
- **Pester 5 substitutes `<token>` in `It` titles**, so test names use plain ASCII to avoid the implicit data-placeholder syntax
- **Two-stage wrapper deprecation** (v2.9 warns + still exports, v3.0 removes) chosen over the locked plan's single-stage approach because removing a function and adding a warning to it are mutually exclusive

## [2.6.0] - 2026-04-25

Combined release covering the v2.5.0 (closed 2026-04-24) and v2.6.0 -- Finding Interaction (closed 2026-04-25) milestones.

### Added
- Smart search in the findings table: pressing Enter cycles through matches (Shift+Enter reverses), an inline `N/M` counter shows position, Esc clears. Active match auto-expands and scrolls into view; previously cycled-to row auto-collapses to keep the table tidy. Reuses the existing `focusFinding` + `highlight-focus` infrastructure (#697)
- Every top-level section header in the report is now collapsible. New `useCollapsibleSection` hook applied to Posture trend, Framework coverage, Findings table, Roadmap, Stryker, and Appendix. `beforeprint` listener auto-expands so PDF/print exports never lose collapsed content. Plain `useState` per the existing no-localStorage policy (#737)
- New `Get-RemediationLane` PowerShell helper in `Common/` is the single source of truth for Now/Next/Later lane bucketing. Build-ReportData precomputes `lane` onto each finding; HTML report and XLSX export both read it instead of duplicating bucketing rules (#715)
- XLSX export gains a **Horizon** column on the Compliance Matrix sheet (color-coded Now=red, Next=amber, Later=blue; empty for Pass) and a new dedicated **Remediation Roadmap** sheet -- one row per actionable finding, grouped by Now/Next/Later, sorted within each group by severity then CheckId. Closes the parity gap with the HTML report's roadmap (#715)
- New `Effort` column on the Compliance Matrix sheet surfacing the registry-derived effort estimate (#715)
- Framework coverage panel CTA shows the filtered count when one or more level chips are active: `View N of TOTAL findings matching L1 + E3 ->`. Reuses the existing `matchProfileToken` helper (#748)
- Inline `L2 contains L3` indicator chip on the CMMC chip row with hover tooltip clarifying that every L3 control is also assessed at L2 by design (verified by probe: zero L3-only-by-controlId checks exist in v2.22.1+ registry) (#744)
- Framework cards in the Framework Quilt carry a rotating chevron affordance in their top-right corner plus keyboard accessibility (`role="button"`, `aria-expanded`, Enter/Space to toggle, `:focus-visible` outline) and a more visible hover state (#743)
- FilterBar Level row appears for CIS M365 as well as CMMC, with L1 / L2 / E3 / E5 only chips. Chips write to the same `filters.profile` field used by the Framework Quilt panel chips, so selecting a level in either place lights up the other (#740)
- CMMC complete posture view in the Framework Quilt -- the CMMC detail panel surfaces EZ-CMMC handoff gaps (out-of-scope / partial / coverable / inherent) alongside the existing L1/L2/L3 coverage stats. `REPORT_DATA.cmmcHandoff` and `REPORT_DATA.cmmcCoverage` are part of the report data contract. `sync-checkid.yml` pulls the handoff artifact on every scheduled sync (#594)
- Clickable CMMC and CIS profile chips in the Framework Quilt expanded panel toggle each level's membership in `filters.profile` (multi-select). The findings table filters to checks whose `fwMeta[fw].profiles` matches at least one active token; the panel's Coverage by Domain bars re-compute against the same filter so the chart and findings stay consistent (#730, #731, #736)

### Changed
- Posture trend section is now opt-in via `-IncludeTrend` on `Invoke-M365Assessment` (threaded through Export-AssessmentReport -> Build-ReportData -> `window.REPORT_DATA.trendOptIn`). Baselines still auto-save for drift comparison; only the trend section visibility is gated. Default behaviour: no trend section unless explicitly requested (#750)
- Remediation block in the findings detail panel splits PowerShell commands from portal navigation steps. New `.remediation-ps` (code-style with violet "PowerShell" label) and `.remediation-portal` (prose with accent "Portal" label) blocks; segments preserve original order but never share a line (#687)
- Roadmap card visual polish: lane-level color tint via `:has()` selector (Now=danger, Next=warn, Later=accent), stronger solid divider between guidance and metadata blocks, severity tag adopts chip palette colors, Learn more block gets accent border (#686)
- Remediation roadmap default lane distribution rebalanced: Warnings and Reviews land in Later by default unless their severity is critical; only Fail-status findings earn a spot in Now / Next. Observed effect on reference tenant (147 tasks): Now 18 / Next 52 (was 126) / Later 77 (was 3) (#709)
- Framework coverage panel is expanded by default on report load; first visible framework opens automatically so L1/L2 chips and Coverage by Domain bars are immediately visible (#735)
- FilterBar FRAMEWORK and DOMAIN dropdowns cluster at the left of their row instead of being pushed apart by a flex-grow rule (#741)
- 12px vertical spacing added between the Executive Summary tile row and the critical-findings banner below it (#742)
- `sync-checkid.yml` declares its CheckID release channel explicitly. Subscribes to the **stable** channel only; defense-in-depth verify-channel step fails the workflow if a preview-channel payload is received. Aligns with the cross-repo channel model from CheckID v0.1
- Removed the local `Get-CmmcLevelsFromControlId` override in `Build-ReportData.ps1` now that CheckID v2.22.1 publishes identity-semantic `frameworks.cmmc.profiles` upstream. Downstream code consumes registry values directly with zero behavioural change
- Dropped "EZ-CMMC" project name from the Handoff gaps panel heading and footnote text in the report. Heading reads `Handoff gaps`; footnote ends `tracked separately.` Counts and chip behaviour unchanged (#732)
- CheckID registry synced to v3.0.0 (additive `frameworks.X.source` field on per-framework mappings; no breaking changes for M365-Assess; all 1106 checks preserved including local extensions)

### Fixed
- Posture trend was silently filtering baselines by tenant GUID while `Invoke-M365Assessment` saves baselines with the tenant domain as the folder-name suffix. `Build-SectionHtml.ps1` now prefers the tenant's `DefaultDomain` from the tenant CSV over the log-derived short-form prefix or the GUID (#733)
- CMMC Level 1 and Level 2 coverage counts were identical on every tenant because CheckID's `registry.json` uniformly tagged every CMMC-mapped check with `profiles=[L1,L2]`. Build-ReportData now derives profiles from the `controlId` string. Observed effect on reference tenant: L1 drops from 233 to 118; L2 and L3 unchanged (now also resolved upstream in CheckID v2.22.1)

## [2.4.0] - 2026-04-22

### Added
- User-controlled text scale cycle in the topbar (A / A+ / A++) — scales finding-title and detail body text without touching chrome; preference persisted in localStorage (#689, #704)
- Expand-all / collapse-all button on the findings table header (#688)
- Explicit "skipped" grey segment on domain-card and framework-quilt bars, with matching muted label and hover tooltip explaining the color legend (#703)
- Print preview auto-expands the first visible framework in the Framework Coverage section via `beforeprint` listener, ensuring framework details always render in the PDF output (#694)

### Changed
- EDIT MODE banner now renders above the topbar (was below) by reordering the Topbar fragment — the existing `position: sticky; top: 0` CSS then pins it to the top of the main column (#693)
- Left sidebar: `DOMAINS` section collapsed by default with a `+` toggle; `DETAILS` renamed to `Findings & action` with an accent top-border for visual emphasis; all `+` expand indicators right-aligned consistently (#695, #702)
- Filter bar restructured into three rows (search / status+severity / framework+domain) and adds `.filter-bar-active` sticky treatment when search or any filter is active (#696)
- Topbar icon-btn-group now right-aligns even when wrapping to a second row in narrow viewports (#700)
- Email authentication posture bars now render as discrete per-domain segments (green for pass, red for fail) instead of a single partial bar — 3 green + 1 red is more legible than a 75% filled bar (#699)
- Domain-card meta counts colored to match their bar segments (pass = success, warn = amber, fail = danger, review = accent, skipped = muted) — the row now doubles as a legend (#703)

### Fixed
- Duplicate subsection headings removed from Domain Posture (Intune / SharePoint / AD-Hybrid / Email Auth panels each render their title exactly once; outer wrapper divs were repeating the internal panel label) (#701)
- Microsoft-managed / Customer-earned Secure Score split tiles hidden when `microsoftScore === 0` — the computation uses an invalid `actionType = 'ProviderGenerated'` discriminator so the split was always broken; tiles will return once the classification logic is corrected (#698)

### Documentation / Branding
- Remaining "Azure AD" literals in PS remediation strings and Setting labels replaced with "Microsoft Entra" across SharePoint B2B, CA device compliance, Entra join/joined devices, PIM role paths, and P1/P2 premium warnings (#667)

## [2.3.1] - 2026-04-21

### Fixed
- Power BI collector now skips gracefully on non-Windows platforms (Linux/macOS) when no service principal is configured; emits an actionable warning instead of hanging on device-code auth (#664)
- Password Hash Sync status corrected to amber "Verify" (instead of red "Disabled") when `OnPremisesLastPasswordSyncDateTime` is absent on an active hybrid tenant — this is normal for Entra Cloud Sync or PHS enabled before any password changes (#665)
- Secure Score panel no longer shows 0 earned points when the tenant has a non-zero score; mapping from `currentScore` now applied correctly (#663)
- Assessment CSV output files now use the correct base filename (was incorrectly including the full script path in some environments) (#666)

### Changed
- "Microsoft Entra Connect" replaces "Azure AD Connect" in all remediation strings and collector output; "Microsoft Entra Cloud Sync" replaces "Azure AD Connect Cloud Sync" (#667, #662)

## [2.3.0] - 2026-04-21

### Added
- Filter state persistence — active section/severity/status/framework filters saved to `localStorage` (scoped per tenant) and restored on report reload (#634)
- `-ReportDensity` parameter (`Compact` | `Comfort`) added to `Export-AssessmentReport` and threaded through to `Get-ReportTemplate`; default `Compact` (no behaviour change) (#646)
- Vibe theme (`-ReportTheme Light`) — repurposed from the prior flat-light palette to a warm rose-gold dark aesthetic; Neon theme hue and contrast boosted (#649, #650)
- Anti-FOUC theme allowlist now derived from the PowerShell `ValidateSet` via reflection — a single source of truth; adding a new theme to the `ValidateSet` automatically protects it from flash (#645)
- N-of-M findings counter displayed in the All Findings table header (#638)
- Search match text highlighted in yellow in the findings results list (#636)
- `learnMore` URLs surfaced in the finding detail panel with a direct link (#637)
- Evidence block (collapsible `<details>`) added to finding detail panel for findings that carry structured evidence data (#640)
- CMMC L1 / L2 / L3 compliance scoring filters added to the compliance overview (#641)

### Fixed
- Print / PDF output quality improvements — dedicated print CSS media query, page-break rules, and hidden interactive controls (#635)

## [2.2.0] - 2026-04-20

### Added
- Roadmap CSV export — "Download CSV" button in the Remediation Roadmap exports the current roadmap table (reflecting any localStorage lane overrides) with columns: Lane, Setting, CheckID, Severity, Effort, Domain, Section, CurrentValue, RecommendedValue, Remediation, LearnMore, ControlRef (#549)
- Evidence field Phase 1 — 5 collectors (CA-MFA-ADMIN-001, ENTRA-SECDEFAULT-001, DEFENDER-ANTIPHISH-001, EXO-AUTH-001, SPO-SHARING-001) emit structured evidence data wired through `REPORT_DATA.findings[].evidence`; React finding detail panel shows a collapsible `<details>` Evidence block (#546)
- AD/Hybrid dashboard panel — `AdHybridPanel` React component in the report home view surfaces hybrid sync status, last sync time, sync type, password hash sync, and AD security finding counts when ActiveDirectory section is in scope (#562)

### Changed
- ISO/IEC 27001 framework label updated to "ISO/IEC 27001 + 27002:2022"; description clarifies that Pass/Fail reflects ISO 27002 implementation guidance mapped to ISO 27001 Annex A control IDs — not the risk-based certification requirement (#618)
- README footer now discloses Claude Code (Anthropic) co-development

### Changed (infrastructure)
- CheckID registry synced to v2.17.0 — 1096 total control entries; BACKUP-ENABLED-001 marked hasAutomatedCheck=false (no collector implemented) (#619)

## [2.1.0] - 2026-04-20

### Added
- Dashboard panels: DNS authentication summary, Intune device categories, mailbox summary, and SharePoint config panels in the report home view (#601)
- Sidebar sub-navigation for long section lists — collapses into a scrollable sub-menu (#599)
- Roadmap deep-link: clicking a finding in the Findings panel now deep-links to its entry in the Remediation Roadmap (#599)
- `intentDesign` flag on findings — collector sets this to suppress false-positive guidance for intentional configurations (#597)
- User staleness metrics (`NeverSignedIn`, `StaleMember` columns) added to user summary data (#597)
- DMARC staged-rollout detection — policy `none` with active reporting now emits a `Review` instead of `Fail` (#597)
- `tenantAgeYears` computed field added to tenant data (derived from `CreatedDateTime`) (#597)
- Framework description and official homepage URL now sourced from registry JSON and surfaced in the framework detail panel; `FW_BLURB` constants serve as fallback (#606, closes #592)

### Changed
- Secure Score card splits `CurrentScore / MaxScore` into two separate stat values — easier to read at a glance (#599)

### Fixed
- Report theme and mode were not applied on initial load — `data-theme="dark"` and `data-mode="comfort"` were invalid CSS selector values; replaced with correct defaults (`neon`/`dark`) and added anti-flash inline script in `<head>` (#604)
- `localStorage` access wrapped in `try/catch` to prevent `SecurityError` when report is opened from `file://` URLs in strict browser environments (#604)

### Changed (infrastructure)
- CheckID registry synced to v2.14.0 — 14 new upstream checks across EXO, Entra, Intune, and Teams domains (#603)

## [2.0.0] - 2026-04-18

### Added
- React 18 UMD report engine — single self-contained HTML file; all CSS/JS inlined via `Get-ReportTemplate.ps1` StringBuilder pipeline (#538–#541)
- `Build-ReportData.ps1` data bridge — PowerShell → `window.REPORT_DATA` JSON; powers the React app with live tenant data (#539)
- Real Secure Score sparkline — collector now fetches 180-day history; label adapts dynamically (2 WK / 2 MO / 6 MO TREND) (#556)
- Framework blurbs and official site links in the framework detail panel (JSX `FW_BLURB` lookup)
- Tenant · Live and MFA · Coverage status cards pinned to sidebar bottom
- Doom-font neon gradient ASCII banner in `Show-AssessmentHeader` — magenta-to-teal 24-bit ANSI gradient across 18 art rows (#569)
- `OnPremisesSyncEnabled` column added to admin role report (`Get-AdminRoleReport.ps1`) — fetched per-user via targeted Graph call; blank for service principals and groups (#573)
- `effort` field wired from control registry into `REPORT_DATA.findings[].effort` — defaults to `'medium'` until upstream registry populates the field (#573)
- Dark high-contrast mode brand-mark legibility fix (theme-scoped CSS override)

### Changed
- Remediation roadmap changed from 3-column grid to single full-width column list for easier reading
- Findings expand panel no longer shows duplicate Remediation block — remediation guidance lives exclusively in the Actions tab
- `-WhiteLabel` switch hides GitHub/Galvnyz attribution in the React report footer
- `-CompactReport` is the v2 replacement for the removed Skip* flags
- Remediation roadmap "How we prioritized" copy updated to accurately reflect severity-based bucketing; effort-weighted quick-win lane noted as pending upstream registry data (#547)
- Progress display reverted to `Write-Progress` — ANSI gradient bar (#570) removed before release due to fragility across console environments (#579)

### Fixed
- `Test-ModuleCompatibility`: `-SkipPurview` now correctly suppresses false EXO downgrade warning when no ExchangeOnline-dependent sections are selected (#580)
- `Show-AssessmentHeader`: output folder and log file paths now displayed in startup banner (#580)

### Removed
- `-CustomBranding`, `-FindingsNarrative`, `-CustomerProfile` parameters removed (#541)
- `New-M365BrandingConfig` removed from `FunctionsToExport` and module loader (#541)

## [1.16.0] - 2026-04-18

### Added
- `-CompactReport` switch replaces `-SkipCoverPage`, `-SkipComplianceOverview`, and `-SkipExecutiveSummary`; QuickScan auto-sets it unless explicitly overridden (#526)
- Auth parameter sets enforced: `AppOnlyCert`, `AppOnlySecret`, `DeviceCode`, `ManagedIdentity`, `ConnectionProfile`, `SkipConnection`, `Interactive` (#526)
- `-Section All` shorthand expands to all 13 sections (#526)
- `-AutoBaseline` switch auto-saves a dated snapshot after each run and compares to the most recent previous snapshot (#526)
- `-ListBaselines` switch displays saved baselines for a tenant and exits without running an assessment (#526)
- `Compare-M365Baseline` public cmdlet generates a drift HTML report from two saved baselines without re-running an assessment (#526)
- Baseline manifests now store `RegistryVersion` and `CheckCount`; cross-version comparisons restrict to shared CheckIDs and surface schema additions/removals separately (#526)
- PDF export via browser `window.print()` button in report nav — replaces unreliable headless-browser generation (#526)
- XLSX output includes a `Drift` sheet when a drift report is present (#526)
- `WhiteLabel` auto-enabled when `-CustomBranding` is supplied without explicitly passing `-WhiteLabel` (#526)
- `Get-RegistryVersion` helper in `AssessmentHelpers.ps1` reads `dataVersion` from `controls/registry.json` (#526)

### Changed
- Wizard Step 5 simplified from 6 options to 2: `CompactReport` and `QuickScan` (#526)
- `-SkipDLP` renamed to `-SkipPurview` to accurately reflect that it skips all three Purview collectors (#526)

### Removed
- `-NoBranding` — superseded by `-WhiteLabel` (#526)
- `-SkipCoverPage`, `-SkipComplianceOverview`, `-SkipExecutiveSummary` — replaced by `-CompactReport` (#526)
- `-Package` — PDF generation moved to browser print button (#526)
- `-FrameworkFilter`, `-FrameworkFilters`, `-FrameworkExport` — framework filtering is HTML-UI-only; all frameworks always rendered (#526)
- `-CisBenchmarkVersion` — dead parameter; CIS version is determined by `controls/frameworks/cis-m365-v6.json` (#526)

### Fixed
- Admin role separation: per-role 404 (role definition absent from tenant) now silently skipped instead of aborting the entire collector (#527)
- Admin role separation: per-principal 404 on `/licenseDetails` for service principals and deleted users now silently skipped (#527)
- EXO Security Config: `Asc-2X1-*` auto-expanding archive auxiliary segment quota warnings suppressed via `-WarningAction SilentlyContinue` on `Get-OwaMailboxPolicy`, `Get-MailboxAuditBypassAssociation`, and `Get-EXOMailbox` (#526)
- Error catch guards switched from `$_.Exception.Message` to `"$_"` for Graph SDK errors where HTTP body only appears in the full ErrorRecord string (#527)

## [1.15.0] - 2026-04-18

### Added
- XLSX Summary sheet: Combined sub-rows per license tier for CIS M365 (e.g. E3 Combined (L1+L2), E5 Combined (L1+L2)) — counts unique findings across both levels, avoiding double-counting (#508)
- XLSX Grouped by Profile sheet: same Combined rows added for each CIS license tier (#508)

### Fixed
- XLSX Grouped by Profile sheet: all data was zero due to `PSObject.Properties.Name` used on a hashtable — replaced with `ContainsKey()` check (#507)
- XLSX Grouped by Profile sheet: individual CIS control IDs (1.1.1, 1.1.2...) were appearing as profile rows — gap rows now filtered via `IsGap` flag (#507)
- Framework Catalog gap rows were always visible instead of appearing only when Detailed Checks is expanded (#505)
- Appendix chip filters were not highlighted on initial page load — `appendixFilterAll(true)` was defined but never called (#505)
- Framework Catalog group table was missing Total Controls and Not Automated columns (#505)
- Admin role separation: `Ensure the required PowerShell module is installed` error message did not match the catch pattern — broadened pattern to cover Graph SDK auth errors (#505, #506)
- Admin role separation: console permission warning added to match `Test-GraphPermissions` output style (#506)

### Changed
- CheckID registry synced to v2.8.0 (#497)

## [1.14.0] - 2026-04-18

### Added
- CMMC L2 collector: `Get-IntuneRemovableMediaConfig` (MP.L2-3.8.7) — enumerates all `storageBlockRemovableStorage` device restriction profiles, one row per profile with assignment status (#467)
- CMMC L2 collector: `Get-EntraAdminRoleSeparationConfig` (SC.L2-3.13.3) — detects privileged roles used for day-to-day access (permanent Global Admin, dual admin+user accounts) (#468)
- 4 new Intune CMMC L2 collectors wired into assessment: `Get-IntuneVpnSplitTunnelConfig`, `Get-IntuneWifiEapConfig`, `Get-IntuneCaRemoteDeviceConfig`, `Get-IntuneAlwaysOnVpnConfig` (#449)
- Framework Catalog full control list with gap rows (controls not yet in assessment), column picker, and per-catalog CSV export (#454, #455)
- CMMC L2 level sub-filter (L1 / L2 pill buttons) in Compliance Overview, mirroring the existing CIS profile sub-filter (#501)

### Changed
- 6 Intune collectors rewritten to emit one row per profile instead of a single aggregate row: `Get-IntuneMobileEncryptConfig`, `Get-IntunePortStorageConfig`, `Get-IntuneAppControlConfig`, `Get-IntuneFipsConfig`, `Get-IntuneAutoDiscConfig`, `Get-IntuneRemovableMediaConfig` — each collector now emits a Fail/Warning sentinel row when no qualifying profiles exist (#503)
- Registry remediation fallback: `Export-AssessmentReport` now falls back to collector-supplied remediation text when `registry.json` has no entry, eliminating blank remediation cells in the Appendix (#491)
- Dark mode contrast fixed for active filter buttons (`--m365a-dark` replaced with `--m365a-primary` for `.fw-checkbox.active` and `.co-profile-btn.active`) (#501)

### Fixed
- `Get-EntraAdminRoleSeparationConfig` returned 404 when querying role assignments with `$expand=principal` — orphaned (deleted) principals cause Graph to reject the expand; removed expand and use `principalId` directly (#502)

## [1.13.0] - 2026-04-17

### Added
- Compliance Overview filter panel revamped: collapsible `<details>` panel with severity chips (Critical/High/Medium/Low/Info), all filter groups unified, localStorage persistence across page reloads (#465)
- CIS profile/level sub-filters in Compliance Overview framework selector: E3 L1 / E3 L2 / E5 L1 / E5 L2 pill buttons, visible only when CIS M365 v6 filter is active (#452)
- Appendix enriched with impact/risk metadata columns (ImpactRationale, SCFWeighting, SCFDomain, SCFControl, Collector, LicensingMin), column picker to toggle visibility, status/severity/collector chip filters, and per-table CSV export (#456)
- Intune Overview dashboard page with metric cards, category coverage grid, and filterable findings table; auto-skips when Intune not in assessment scope (#470)
- DNS SERVFAIL detection: `Test-DnsZoneAvailable` emits DNS-ZONE-001 (High) and suppresses all downstream DNS checks to prevent false positives on broken zones (#460)
- RFC 7505 null MX and defensive lockdown pattern recognized: null SPF + null MX + DMARC reject/quarantine emits DNS-LOCKDOWN-001 (Pass) instead of cascading failures (#461)

### Changed
- Framework Catalog scoring method labels now display human-readable names (e.g. "Profile Compliance" instead of "profile-compliance") (#457)
- Framework Catalog summary stats enriched with descriptive `title` tooltips and plain-language labels ("Checks Assessed", "Pass Rate", "Coverage") (#458)
- Sections with a single table automatically expand to fill available viewport height; expand button hidden (#459)
- Collaboration Settings dashboard tiles updated with status badges, group headers (SharePoint & OneDrive / Microsoft Teams), and descriptive tooltips (#464)
- CheckID registry synced to v2.6.1 (4 new CMMC L2 Phase 4 checks: INTUNE-VPNCONFIG-001, INTUNE-WIFI-001, CA-REMOTEDEVICE-001, INTUNE-REMOTEVPN-001) (#482)
- Sync workflow now normalizes Windows-1252 bytes to UTF-8 after each CheckID download, preventing recurrence of encoding corruption

### Fixed
- CIS assessed check count now consistent between Compliance Overview card and Framework Catalog — both deduplicate by parent CheckId (strips sub-number suffix) (#453)
- Compliance Overview no longer shows unmapped rows (—) when a framework filter chip is active (#451)
- `cmmc.json`, `hipaa.json`, and `stig.json` corrected from Windows-1252 encoding (0x97 em dash, 0xa7 section sign) to proper UTF-8 (#485)
- Identity collectors 02-07d missing `RequiredServices` annotation — Graph connected too late, causing up to 6 collectors to be silently skipped (#473)

## [1.12.0] - 2026-04-16

### Added
- Policy drift detection: `-SaveBaseline <label>` saves the current assessment as a named JSON snapshot; `-CompareBaseline <label>` compares the next run against it and adds a "Drift Analysis" page to the HTML report with Regressed/Improved/Modified/New/Removed classification (#370)
- `impactRationale` surfaced in Remediation Action Plan — "Why it matters:" sub-line rendered below each remediation cell, drawn from `registry.json` for all 254 checks (#424)

## [1.11.0] - 2026-04-16

### Added
- DNS-MX-001: MX record verification check — Pass when MX resolves to `*.mail.protection.outlook.com`, Warning for third-party relays (Proofpoint, Mimecast, etc.), Fail when no MX record exists (#423)
- Column picker extended to all section tables (previously only security-config tables had it) (#412)
- Per-table CSV export button in control bar — client-side JS, respects active status filters and hidden columns; filename `<Section>_<Tenant>_<Date>.csv` (#418)
- Graphical emphasis on Expand Table button: accent-colored border, icon, and distinct hover state (#417)

### Changed
- Column picker merged into the status filter bar (no longer a separate element above it) (#413)
- Status chips consistently color-coded across all tables: Fail=red, Warning=amber, Review=purple, Pass=green, Info=grey (#414)
- Hybrid section demoted to bottom of left nav when `onPremisesSyncEnabled` is false/null; muted badge indicates cloud-only (#415)
- EXO-AUDIT-001 setting name updated to `Exchange Org Audit Config`; COMPLIANCE-AUDIT-001 updated to `Unified Audit Log (UAL) Ingestion` (#420)
- SPO-SYNC-001 and SPO-ACCESS-002 empty `CurrentValue` now emits `'Not configured'` or `'Could not retrieve via Graph API'` instead of blank (#421)

### Fixed
- ENTRA-ENTAPP-020 excluded Microsoft first-party service principals (`appOwnerOrganizationId == f8cdef31...`) from credential hygiene check, eliminating 47+ false positives on E5 tenants (#419)
- Status filter chips and All/None buttons now apply correctly across all section tables (#416)
- Non-security-config table rows (MFA Report, Admin Roles, Conditional Access list, App Registrations, etc.) were hidden on load because the JS status filter defaulted to `display:none` when no status checkboxes existed (#440)

## [1.10.1] - 2026-04-15

### Fixed
- Entra Security Config and EXO Security Config collectors returned 0 items due to
  `Add-Setting @{ }` hashtable literal in catch blocks binding entire object to `$Category` (#431)
- Authenticator fatigue protection check threw 'Cannot index into a null array' when
  `featureSettings` sub-properties are absent on fresh tenants (#431)
- Password hash sync check swallowed result via throw-to-catch anti-pattern;
  null org data now emits a Review row instead of a silent Write-Warning (#431)

## [1.10.0] - 2026-04-15

### Added
- Remediation Action Plan page in HTML report with severity/section chip filters (#401)
- Per-table column visibility picker (CheckId, Category, RecommendedValue hidden by default)
- Universal compact/expand toggle for all section tables
- Bar chart in Remediation Action Plan header showing checks by section
- Numbered index column in Appendix: Checks Run table
- Purview compliance checks: DLP workload coverage, alert policies, auto-labeling, comms compliance (#409)
- XLSX compliance matrix: 5 new SCF columns (ImpactSeverity, SCFDomain, CSFFunction, etc.) and Verification sheet (#408)
- CheckID v2.0.0 schema compatibility (scf/impactRating objects, E3/E5 licensing minimum) (#405)
- 8 missing registry entries restored: CA-NAMEDLOC-001, CA-REPORTONLY-001, CA-SESSION-001, SPO-ACCESS-001/002, SPO-SITE-001/002, SPO-VERSIONING-001 (#411)
- Project CLAUDE.md with architecture overview and key workflows (#411)

### Changed
- QuickScan auto-applies compact report format (SkipCoverPage, SkipExecutiveSummary, SkipComplianceOverview)
- PSGallery package optimized (~8MB to ~4MB via PNG compression and JSON minification)

### Fixed
- Bar chart section counts were all zero due to ForEach-Object `$_` variable shadowing in nested Where-Object
- Remediation Action Plan chart card visual cohesion (removed double-card background, added left border divider)
- Severity row hover now shows white text on all section, data, and remediation tables (removed opacity fade)
- Null-array exceptions in Entra password checks when directory settings or authenticator feature settings are absent (#426)
- Null-array exceptions in CA sign-in frequency checks when sessionControls is absent from a policy (#426)
- EXO hidden mailboxes OPATH filter boolean type mismatch causing 400 Bad Request errors (#425)
- EXO transient server-side errors now caught and reported as Review status instead of surfacing as warnings (#425)
- Get-Mailbox ResultSize warnings suppressed with -WarningAction SilentlyContinue (#425)
- Issues log now captures technical collector failures, not only permission errors (#425)
- DNS false positives for .onmicrosoft.com domains filtered at source (carried from #397)

## [1.9.0] - 2026-04-07

### Added
- **QuickScan triage report format** -- `-QuickScan` now automatically omits the cover page, executive summary, and compliance overview to produce a compact, action-focused report. Each section can be individually re-enabled with `-SkipCoverPage:$false`, `-SkipExecutiveSummary:$false`, or `-SkipComplianceOverview:$false`. (#372)

### Fixed
- **DNS false-positive failures for .onmicrosoft.com domains** -- SPF, DKIM, and DMARC checks were evaluating Microsoft-managed `.onmicrosoft.com` accepted domains and marking tenants as Fail when those domains had no DNS records (they cannot, by design). These domains are now filtered at the source before any DNS check runs. (#394)

## [1.8.1] - 2026-04-07

### Fixed
- **Connection profile + app reg regression** -- `Test-GraphTokenValid` was running before the first Graph connection, causing all Graph-dependent sections to be skipped with "Graph token expired" on every run. The check now only fires when Graph was already connected in a prior section. (#395)

## [1.8.0] - 2026-04-07

### Added
- **6 new SharePoint security checks** -- site sharing vs tenant policy (SPO-SITE-001), sensitive site external sharing (SPO-SITE-002), site admin visibility (SPO-SITE-003), CA coverage for SharePoint (SPO-ACCESS-001), unmanaged device sync restriction (SPO-ACCESS-002), version history configuration (SPO-VERSIONING-001). Registry: 304 entries (219 automated). (#382)
- **Device code token expiry detection** -- `Test-GraphTokenValid` added to AssessmentHelpers; pre-section token check skips Graph-dependent collectors with a Warning if the token has expired mid-run; startup warning advises using Interactive or Certificate auth for long assessments. (#380)

### Changed
- **SharePoint Review statuses replaced with Warning** -- SPO-SESSION-001, SPO-MALWARE-002, SPO-B2B-001, SPO-SHARING-008 now emit Warning with "Could not verify" when the Graph/beta API is unavailable, instead of silently returning Review. (#383)
- **SharePoint sharing thresholds hardened** -- SPO-SHARING-001 `externalUserAndGuestSharing` escalated to Fail; SPO-SHARING-004 anonymous links escalated to Fail; SPO-SHARING-003/005/006 null/missing values escalated to Warning; SPO-SYNC-002 and SPO-LOOP-001/002 evaluate to Pass/Warning/Review instead of always Info. (#381)
- **Power BI API failures now surface as Warning** -- connection errors no longer silently set `$allSettings = @()` causing all CIS 9.x checks to return Review; a sentinel Warning entry is emitted with "Could not verify -- API unavailable". (#357)
- **CI line coverage gate raised from 50% to 65%** -- reflects improved test baseline after 495-test coverage sweep (PRs #386-#388). (#389)

## [1.7.0] - 2026-04-06

### Added
- **`-DryRun` switch** -- preview sections, services, Graph scopes, and check counts without connecting or collecting data. Useful for first-time setup validation and CI/CD dry runs. (#363)
- **5 new Conditional Access security checks** -- report-only policy detection (CA-REPORTONLY-001), trusted IP named location risk (CA-NAMEDLOC-001), persistent browser without device compliance (CA-SESSION-001), combined risk policy anti-pattern (CA-RISKPOLICY-001), Tier-0 role coverage gaps (CA-ROLECOVERAGE-001). Registry: 298 entries (214 automated). (#368)
- **Enriched sidebar nav badges** -- sections without security findings now show contextual badges: gray "skip" for skipped sections, neutral item count for inventory/data sections. (#374)
- **License-skipped check details in compliance overview** -- callout now lists each skipped check by ID, name, and required service plan instead of just a count. (#360)

### Changed
- **Framework catalog "Findings" renamed to "Automated Checks"** -- clarifies the distinction between our security checks and the framework's control definitions. Coverage column now shows percentages with hover tooltip for fractions. (#369, #374)
- **Framework scoring aligned** -- Info-status findings excluded from pass rate denominators in both ComplianceOverview and FrameworkCatalog. Warning and Review shown as separate columns in catalog group tables instead of lumped "Other". (#369, #373)
- **Section header layout** -- collector chips moved directly under heading for visibility, callouts wrapped in flex container for side-by-side display, duplicate Expand/Collapse buttons removed. (#351, #356)
- **Persistent banners** -- hero banner and QuickScan banner now visible on every page in paginated mode, not just the overview. (#356, #359)
- **All 15 framework tags colored** -- fixed CSS class mismatches for Essential Eight, CIS Controls v8, and Entra STIG. Each framework now has a unique color in both light and dark mode. (#374)
- **Chip error text widened** -- max-width increased from 140px to 280px, expanded state unlimited. Collector chip max-width increased from 340px to 480px. (#356)

### Fixed
- **License gating ran before Graph connection** -- `Resolve-TenantLicenses` called `Get-MgSubscribedSku` before Graph connected, causing a warning on every run and silently disabling license gating. Moved to post-Graph-connect block with isolated error handling. (#353, #355)
- **Services not disconnected after assessment** -- Graph, EXO, and Purview sessions now cleanly disconnect after assessment completes. (#354, #355)
- **Progress summary printed twice** -- silent initialization before connection, authoritative summary with license data printed once after Graph connects. (#355)

## [1.6.0] - 2026-04-03

### Added
- Value Opportunity integration tests validating full collector pipeline (#348)
- Unit tests for Build-ValueOpportunityHtml report rendering (#348)
- MailboxSettings.Read Graph permission in app registration setup
- Purview.ApplicationAccess and EXO API permissions in consent function
- CheckId cross-reference validation in sku-feature-map tests

### Changed
- Replaced STANDARD sentinel in sku-feature-map.json with real Microsoft service plan IDs for accurate license detection (#346)
- Value Opportunity bar chart colors now use CSS variables for dark mode support
- Improved table header hover transitions across report

### Fixed
- Value Opportunity showing 0% adoption due to STANDARD sentinel auto-licensing all features (#346)
- Secure Score M365 Average showing N/A due to Graph SDK AdditionalProperties deserialization (#350)
- Broken CSS variable reference (--m365a-bg) in Value Opportunity stat cards
- Duplicate .section-description CSS rule in report template
- PSScriptAnalyzer failure from unapproved verb Analyze-ValueOpportunity (#350)

## [1.5.0] - 2026-04-03

### Added
- **License-aware check gating** -- automatically skips checks requiring service plans the tenant does not have (e.g., PIM checks skipped on E3-only tenants). Uses `Get-MgSubscribedSku` service plan detection instead of tier-based mapping to handle bundles, add-ons, and standalone licenses correctly. 25 checks mapped to specific plans (AAD_PREMIUM_P2, ATP_ENTERPRISE, LOCKBOX_ENTERPRISE, INTUNE_A, INFORMATION_PROTECTION_COMPLIANCE). Compliance overview shows info callout with skip count. (#268, #333)
- **`-QuickScan` switch** -- runs only Critical and High severity checks for faster CI/CD pipelines and daily monitoring. Collectors with no qualifying checks are skipped entirely. Report shows amber "Quick Scan Mode" banner. Available in wizard as option 6. Composes with license gating for smallest possible check set. (#273, #335)
- **Security Defaults gap analysis** -- new check ENTRA-SECDEFAULT-002 evaluates CA policy coverage across 4 areas (MFA-all, legacy auth block, admin MFA, Azure Management MFA) when Security Defaults is OFF. Pass/Review/Fail based on coverage. Self-contained Graph call, no cross-collector dependency. (#270, #332)
- **App security cluster** -- 21 new enterprise application security checks (ENTRA-ENTAPP-001 through 021) covering Tier 0 permission classification, credential hygiene, attack path analysis, reply URI/consent validation, and verified publisher enforcement. Expanded dangerous permissions from 10 to 49 (41 Tier 0 + 8 Tier 1). (#324, #325, #326, #328)
- **Entra ID STIG V1R1** -- 15th compliance framework with 10 Entra-specific DISA STIG controls and severity-coverage scoring. (#327, #328)
- **Microsoft Fluent UI sidebar icons** -- replaced 16 custom SVGs with official Fluent UI System Icons (Regular 20px, MIT licensed) for consistent Microsoft product aesthetic. (#305, #330)
- **Email tabbed protocol cards** -- replaced accordion with tabbed interface for SPF/DKIM/DMARC/MTA-STS explainers. ARIA accessible, responsive, print-friendly. (#307, #331)

### Changed
- **Registry licensing schema** -- migrated from tier-based `licensing.minimum` (E3/E5) to service plan detection `licensing.requiredServicePlans` (array of ServicePlanName values). OR logic: check runs if tenant has any listed plan. 294 entries migrated. (#268, #333)
- **Initialize-CheckProgress** -- now accepts composable `TenantLicenses` and `SeverityFilter` parameters for license gating and QuickScan respectively. (#268, #273)
- **Registry expanded** -- 295 entries (211 automated), up from 294.

### Fixed
- **Entra STIG scoring** -- corrected scoring method from invalid `pass-rate` to `severity-coverage`. (#329)

## [1.2.0] - 2026-04-02

### Added
- **Admin MFA strength classification** -- MFA Report now includes `MfaStrength` column (Phishing-Resistant/Standard/Weak/None) and new ENTRA-ADMIN-004 security check flags Global Administrators lacking phishing-resistant MFA methods. (#318)
- **Paginated report navigation** -- sidebar nav with section list, status badges, hash routing, browser back/forward, keyboard arrows, "Show All" toggle, and mobile hamburger menu. Report sections are now focused pages instead of one long scroll. (#288, #303)
- **Compact hero banner** -- dark branded banner with cropped logo replaces full-screen cover page on screen. Full cover preserved for print/PDF only. (#306)
- **Service-area breakdown chart** -- SVG stacked bar chart in executive summary showing pass/fail/warning/review per service area. Uses CSS variables for dark mode. (#276, #293)
- **Inline explanation callouts** -- per-section "Read More..." toggle consolidating section descriptions, protocol explainers, and contextual tips under one collapsed control. (#275, #292, #306)
- **Checks-run appendix** -- audit trail at end of report listing every security check executed with CheckId, Setting, Category, Status, and Section. (#278, #294)
- **RiskSeverity column in XLSX** -- compliance matrix now includes color-coded risk severity (Critical/High/Medium/Low) from risk-severity.json. (#278, #294)
- **`-OpenReport` switch** -- auto-opens the HTML report in the default browser after generation. Wired through both Export-AssessmentReport.ps1 and Invoke-M365Assessment.ps1. (#278, #294)
- **Footer repo link** -- "Generated by M365 Assess" is now a clickable link to the GitHub repo. (#306)

### Changed
- **Get-EntraSecurityConfig.ps1 decomposed** -- 1,753-line monolith split into ~110-line orchestrator + 5 focused helpers (PasswordAuth, AdminRole, ConditionalAccess, UserGroup, Helpers). Migrated to SecurityConfigHelper contract. (#256, #290)
- **Get-DefenderSecurityConfig.ps1 decomposed** -- 1,040-line monolith split into ~90-line orchestrator + 6 focused helpers (AntiPhishing, AntiSpam, AntiMalware, SafeAttLinks, PresetZap, Helpers). Migrated to SecurityConfigHelper contract. (#257, #291)
- **All 13 collectors now on SecurityConfigHelper contract** -- `$deferredCollectors` exclusion list eliminated. (#290, #291)
- **Collector tables expanded by default** -- pagination removes the need to collapse content for scroll management. (#306)
- **Combined Overview page** -- Executive Summary and Organization Profile merged into single sidebar entry. (#306)
- **Asset discovery priority** -- cropped logo variants preferred over full-size originals. (#306)

## [1.1.0] - 2026-04-01

### Added
- **SecurityConfigHelper contract** -- shared `Initialize-SecurityConfig`, `Add-SecuritySetting`, and `Export-SecurityConfigReport` functions eliminate duplicated `Add-Setting` boilerplate across collectors. ValidateSet enforcement on Status field rejects invalid values at the source. (#236, #282)
- **74 contract tests** -- unit tests for all 3 SecurityConfigHelper functions plus structural compliance tests verifying all 11 migrated collectors follow the contract pattern. Full suite: 811 passing. (#238, #285)
- **13 public module cmdlets** -- individual security collectors exported as `Get-M365*SecurityConfig` functions. Users can now run `Get-M365ExoSecurityConfig`, `Get-M365EntraSecurityConfig`, etc. standalone after `Import-Module M365-Assess`. (#241, #287)
- **Graph API scope validation** -- pre-flight permission check runs after first Graph connection, warning about missing scopes grouped by affected section. Detects app-only auth and skips gracefully. (#272, #281)
- **Mailbox delegation audit** -- `Get-MailboxPermissionReport.ps1` wired into Email section orchestrator for FullAccess/SendAs/SendOnBehalf reporting. (#269, #280)
- **Hidden mailbox detection** -- `EXO-HIDDEN-001` check flags user mailboxes hidden from GAL as potential compromise indicators, mapped to MITRE T1564. (#277, #280)

### Changed
- **Export-AssessmentReport.ps1 decomposed** -- 4,278-line monolith split into 4 focused files: `ReportHelpers.ps1` (225 lines), `Build-SectionHtml.ps1` (1,355 lines), `Get-ReportTemplate.ps1` (2,411 lines), and a 341-line orchestrator. Zero behavior change. (#235, #286)
- **8 collectors migrated to SecurityConfigHelper** -- replaced ~240 lines of duplicated boilerplate across Forms, Intune, Compliance, PowerBI, Purview Retention, DNS, EntApp, and CA collectors. (#283, #284)
- **Module install prompts improved** -- ImportExcel and MicrosoftPowerBIMgmt promoted from Optional to Recommended tier with `[Y/n]` default-yes prompts and NonInteractive auto-install. (#254, #280)

## [1.0.1] - 2026-03-30

### Fixed
- **Defender preset security policies** -- tenants with Standard or Strict preset security policies enabled no longer show false failures for anti-phishing, anti-spam, anti-malware, Safe Links, and Safe Attachments checks. Preset-managed policies are detected via `Get-EOPProtectionPolicyRule` and `Get-ATPProtectionPolicyRule` and reported as "Managed by [Standard/Strict] preset security policy" with Pass status. (#245)

## [1.0.0] - 2026-03-30

### Added
- **First public release** -- M365 Assess is now a proper PowerShell module ready for PSGallery publishing
- 8 Graph sub-modules declared in manifest RequiredModules (was 3) -- `Install-Module M365-Assess` now pulls in all dependencies
- 37 new Pester tests across 6 files: Connect-Service, Resolve-DnsRecord, Test-BlockedScripts, SecureScoreReport, StrykerIncidentReadiness, HybridSyncReport
- Interactive optional module install prompt -- users are offered to install ImportExcel and MicrosoftPowerBIMgmt when missing (default N)
- ImportExcel pre-flight detection with XLSX export skip warning
- Module version table displayed after successful repair
- Coverage summary in CI workflow job summary
- Skip-nav link, `.sr-only` utility, ARIA attributes, and table captions for HTML report accessibility
- `docs/QUICKSTART.md` for first-run setup on fresh Windows machines

### Changed
- **Dark mode CSS variables** -- cloud badges, DKIM badges, and status badges now use CSS variables instead of hardcoded hex; 11 redundant `body.dark-theme` overrides removed
- **Error handling standardized** -- `Assert-GraphConnection` helper replaces 56 duplicated connection checks across 28 collectors (-252 lines)
- All `ErrorActionPreference = 'Continue'` files now have explanatory comments
- README updated for `src/M365-Assess/` module structure -- all examples use `Import-Module` pattern
- "Azure AD Connect" renamed to "Microsoft Entra Connect" throughout
- Null comparisons updated to PowerShell best-practice `$null -ne $_` form
- Magic `Start-Sleep` values replaced with named `$errorDisplayDelay` constant
- Empty check progress now shows feedback message instead of silent return

### Fixed
- DKIM badges had no dark mode support -- appeared as light-theme colors on dark backgrounds
- Hardcoded badge text colors broke dark mode contrast in some themes

## [0.9.9] - 2026-03-29

### Changed
- **Repo restructure** — all module files moved to `src/M365-Assess/` for clean PSGallery publishing (`Publish-Module -Path ./src/M365-Assess`)
- **Orchestrator decomposition** — `Invoke-M365Assessment.ps1` reduced from 2,761 to 971 lines; 8 focused modules extracted to `Orchestrator/` directory
- **`.psm1` module structure** — proper `M365-Assess.psm1` wrapper with `FunctionsToExport`, `Import-Module` and `Get-Command` now work correctly
- **Assets consolidated** — two `assets/` folders merged into single `src/M365-Assess/assets/` (branding + SKU data)

### Removed
- **ScubaGear integration** — removed wrapper, permissions script, docs, and all tool-specific code paths. CISA SCuBA compliance framework data retained

### Added
- **PSGallery publish workflow** — `release.yml` validates, creates GitHub Release, and publishes to PSGallery on version tags
- **21 PSGallery readiness tests** — manifest validation, FileList integrity, module loading, package hygiene
- **Expanded PSGallery tags** — Compliance, Audit, NIST, SOC2, HIPAA, ZeroTrust, SecurityBaseline
- PSGallery install instructions in README and release process in CONTRIBUTING.md
- Interactive Module Repair with `-NonInteractive` support
- Blocked script detection (NTFS Zone.Identifier)
- Section-aware module detection
- EXO version pinning to 3.7.1
- msalruntime.dll auto-fix
- 24 Pester tests for module repair, headless mode, and blocked script detection

## [0.9.8] - 2026-03-20

### Added
- **Stryker Incident Readiness** — 9 new security checks ported from StrykerScan, covering attack vectors from the Stryker Corporation cyberattack (March 2026):
  - ENTRA-STALEADMIN-001: Admin accounts inactive >90 days
  - ENTRA-SYNCADMIN-001: On-prem synced admin accounts (compromise path)
  - CA-EXCLUSION-001: Privileged admins excluded from CA policies
  - ENTRA-ROLEGROUP-001: Unprotected groups in privileged role assignments
  - ENTRA-APPS-002: App registrations with dangerous Intune write permissions
  - INTUNE-MAA-001: Multi-Admin Approval not enabled
  - INTUNE-RBAC-001: RBAC role assignments without scope tags
  - ENTRA-BREAKGLASS-001: Break-glass emergency access account detection
  - INTUNE-WIPEAUDIT-001: Mass device wipe activity (attack indicator)
- New collector: `Security/Get-StrykerIncidentReadiness.ps1` with full control registry mappings (NIST 800-53, CISA SCuBA, CIS M365 v6, ISO 27001, MITRE ATT&CK)
- Automated security check count increased from 160 to 169

## [0.9.7] - 2026-03-19

### Added
- XLSX export auto-discovers framework columns from JSON definitions (#138)
- `-CisBenchmarkVersion` parameter for future CIS v7.0 upgrade path (#156)
- CheckID PSGallery module as primary registry source with local fallback (#139)
- Profile-based frameworks render as inline tags in XLSX (e.g., `1.1.1 [E3-L1] [E5-L1]`)
- 3 new Pester tests for Import-ControlRegistry (severity overlay, CisFrameworkId, fallback)

### Changed
- DLP collector removes redundant session checks, saving ~15-30s per run (#164)
- XLSX export uses 14 dynamic framework columns (was 13 hardcoded)
- Import-ControlRegistry accepts `-CisFrameworkId` parameter for reverse lookup
- CI sync-checkid job renamed to reflect fallback cache role

### Removed
- 17 legacy flat framework properties from finding object (CisE3L1, Nist80053Low, etc.)
- Redundant `Get-Command` and `Get-Label` session checks from DLP collector

## [0.9.6] - 2026-03-19

### Added
- JSON-driven framework rendering: auto-discover frameworks from `controls/frameworks/*.json` via `Import-FrameworkDefinitions.ps1` (#67)
- `Export-ComplianceOverview.ps1`: extracted compliance overview into standalone function (~230 lines)
- `Frameworks` hashtable on each finding object for dynamic framework access
- Wizard Report Options step: toggle Compliance Overview, Cover Page, Executive Summary, Remove Branding, and Limit Frameworks interactively
- Numbered framework sub-selector with all 13 families and Select All/None shortcuts
- `-AcceptedDomains` parameter on `Get-DnsSecurityConfig.ps1` for cached domain passthrough
- CSS classes for new framework tags: `.fw-fedramp`, `.fw-essential8`, `.fw-mitre`, `.fw-cisv8`, `.fw-default`, `.fw-profile-tag` (light + dark theme)
- 13 Pester tests for `Import-FrameworkDefinitions`
- `FedRAMP`, `Essential8`, `MITRE`, `CISv8` added to `-FrameworkFilter` ValidateSet

### Changed
- Compliance overview now renders 14 framework-level columns (down from 16 profile-level columns) with inline profile tags
- CI consolidated from 5 jobs to 3: single "Quality Gates" job (lint + smoke + version), full Pester, and push-only CheckID sync
- Branch protection enabled on `main` requiring Quality Gates to pass before merge
- Public group owner check uses client-side visibility filter (avoids `Directory.Read.All` requirement)
- Orchestrator passes cached accepted domains to deferred DNS collector (avoids EXO session timeout)
- Framework JSON fixes: `displayOrder`/`description` added to cis-m365-v6 and nist-800-53, `soc2-tsc` frameworkId corrected to `soc2`, Unicode corruption fixed in hipaa/stig/cmmc

### Removed
- 12 catalog CSV files in `assets/frameworks/` (replaced by `totalControls` in framework JSONs, -2,833 lines)
- Hardcoded `$frameworkLookup`, `$allFrameworkKeys`, `$cisProfileKeys`, `$nistProfileKeys` from report script

## [0.9.5] - 2026-03-17

### Changed
- Remove all backtick line continuations from 10 security collectors (1,216 total), replacing with splatting (@params) pattern (#130, #131, #132)
- Document ErrorActionPreference strategy with inline comments across all 12 collectors (#135)

### Added
- Write-Warning when progress display helpers (Show-CheckProgress.ps1, Import-ControlRegistry.ps1) are missing (#133)
- `-CheckOnly` staleness detection switch for Build-Registry.ps1 (#134)
- Pester regression test scanning collectors for backtick line continuations (#136)
- CONTRIBUTING.md with error handling convention documentation (#135)

## [0.9.4] - 2026-03-15

### Added
- Cross-platform CI: lint + smoke tests on ubuntu-latest and macos-latest (#103)
- PSGallery feasibility report (`docs/superpowers/specs/2026-03-15-psgallery-feasibility.md`)

### Changed
- CI lint job now runs on all 3 platforms (Windows, Linux, macOS)
- New `smoke-tests` job runs platform-agnostic Pester tests cross-platform
- Full Pester suite and version check remain Windows-only
- PSGallery packaging (#120) deferred to v1.0.0 (requires .psm1 wrapper restructuring)

## [0.9.3] - 2026-03-15

### Added
- Copy-to-clipboard button for PowerShell remediation commands in HTML report (#121)
- Pester consistency tests for metadata drift prevention (#104)
  - Manifest FileList coverage, framework count, section names, registry integrity, version consistency

### Fixed
- Dynamic zebra striping now applies to td cells for dark mode visibility (#125)

## [0.9.1] - 2026-03-15

### Changed
- **Breaking:** `-ClientSecret` parameter now requires `[SecureString]` instead of plain text (#111)
- EXO/Purview explicitly reject ClientSecret auth instead of silent fallthrough (#112)
- Framework count in exec summary uses dynamic `$allFrameworkKeys.Count` instead of hardcoded 12 (#100)

### Fixed
- PowerBI 404/403 error parsing with actionable messages (#106)
- SharePoint 401/403 guides users to consent `SharePointTenantSettings.Read.All` (#116)
- Teams beta endpoint errors use try/catch + Write-Warning instead of SilentlyContinue (#115)
- Null-safe `['value']` array access across 5 collector files (47 insertions) (#114)
- PIM license vs config detection distinguishes "not configured" from "missing P2 license" (#117)
- SOC2 SharePoint dependency probe with module-missing vs not-connected messaging (#110)
- DeviceCodeCredential stray errors no longer crash Entra and Teams collectors
- PowerBI child process no longer prompts for Service parameter

### Added
- 5 new Pester tests for PowerBI disconnected, 403, and 404 scenarios (#113)
- COMPLIANCE.md updated to 149 automated checks, 233 registry entries (#99)
- CONTRIBUTING.md with Pester testing guidance and PR template checklist (#101)
- Registry README documenting CSV-to-JSON build pipeline (#102)

## [0.9.0] - 2026-03-14

### Added
- Power BI security config collector with 11 CIS 9.1.x checks (`PowerBI/Get-PowerBISecurityConfig.ps1`)
- 14 Pester tests for Power BI collector (pass/fail/review scenarios)
- `-ManagedIdentity` switch for Azure managed identity authentication (Graph + EXO)
- `-ClientSecret` parameter exposed on orchestrator for app-only Graph auth
- Power BI section wired into orchestrator (opt-in), Connect-Service, wizard, and collector maps
- PowerBI and ActiveDirectory added to report `sectionDisplayOrder`
- SECURITY.md and COMPATIBILITY.md added to README documentation index

### Changed
- Registry updated: 11 Power BI checks now automated (149 total automated, 233 entries)
- Section execution reordered to minimize EXO/Purview reconnection thrashing
- ScubaProductNames help text corrected to "seven products" (includes `powerbi`)
- `.PARAMETER Section` help now lists all 13 valid values
- Manifest FileList updated with 7 previously missing scripts (Common helpers + SOC2)

### Fixed
- 6 validated issues from external code review addressed on this branch

## [0.8.5] - 2026-03-14

### Changed
- Version management centralized to `M365-Assess.psd1` module manifest (single source of truth)
- Runtime scripts (`Invoke-M365Assessment.ps1`, `Export-AssessmentReport.ps1`) now read version from manifest via `Import-PowerShellDataFile`
- Removed `.NOTES Version:` lines from 23 scripts (no longer needed)
- CI version consistency check simplified from 25-file scan to 3-location verification

## [0.8.4] - 2026-03-14

### Added
- Pester unit tests for all 9 security config collectors (CA, EXO, DNS, Defender, Compliance, Intune, SharePoint, Teams + existing Entra), bringing total test count from 137 to 236
- Edge case test for missing Global Administrator directory role

### Changed
- Org attribution updated to Galvnyz across repository
- CLAUDE.md testing policy updated: Pester tests are now part of standard workflow (previously "on demand only")

### Fixed
- Unsafe array access in Get-EntraSecurityConfig.ps1 when Global Admin role is not activated (#88)
- Unsafe array access in Export-AssessmentReport.ps1 when tenantData is empty (#89)

## [0.8.3] - 2026-03-14

### Added
- Dark mode toggle with CSS variable theming and accessibility improvements
- Email report section redesigned with improved flow and categorization

### Fixed
- Print/PDF layout broken for client delivery (#78)
- MFA adoption metric using proxy data instead of registration status (#76)

## [0.8.2] - 2026-03-14

### Added
- GitHub Actions CI pipeline: PSScriptAnalyzer, Pester tests, version consistency checks
- 137 Pester tests across smoke, Entra, registry, and control integrity suites
- Dependency pinning with compatibility matrix

### Fixed
- Global admin count now excludes breakglass accounts (#72)

## [0.8.1] - 2026-03-14

### Added
- 6 CIS quick-win checks: admin center restriction (5.1.2.4), emergency access accounts (1.1.2), password hash sync (5.1.8.1), external sharing by security group (7.2.8), custom script on personal sites (7.3.3), custom script on site collections (7.3.4)
- Authentication capability matrix with auth method support, license requirements, and platform requirements

### Changed
- Registry expanded to 233 entries with 138 automated checks
- Synced version numbers across all 23 scripts to 0.8.1
- CheckId Guide rewritten with current counts, sub-numbering docs, supersededBy pattern, and new-check checklist
- Added Show-CheckProgress and Export-ComplianceMatrix to version tracking list

### Fixed
- Dashboard card coloring inconsistency in Collaboration section (switch statement semicolons)
- Added ActiveDirectory and SOC2 sections to README Available Sections table

## [0.8.0] - 2026-03-14

### Added
- Conditional Access policy evaluator collector with 12 CIS 5.2.2.x checks
- 14 Entra/PIM automated CIS checks (identity settings + PIM license-gated)
- DNS security collector with SPF/DKIM/DMARC validation
- Intune security collector (compliance policy + enrollment restrictions)
- 6 Defender and EXO email security checks
- 8 org settings checks (user consent, Forms phishing, third-party storage, Bookings)
- 3 SharePoint/OneDrive checks (B2B integration, external sharing, malware blocking)
- 2 Teams review checks (third-party apps, reporting)
- Report screenshots in README (cover page, executive summary, security dashboard, compliance overview)
- Updated sample report to v0.8.0 with PII-scrubbed Contoso data

### Changed
- Registry expanded to 227 entries with 132 automated checks across 13 frameworks
- Progress display updated to include Intune collector
- 11 manual checks superseded by new automated equivalents

## [0.7.0] - 2026-03-12

### Added
- 8 automated Teams CIS checks (zero new API calls)
- 8 automated Entra/SharePoint CIS checks (2 new API calls)
- Compliance collector with 4 automated Purview CIS checks
- 5 automated EXO/Defender CIS checks
- Expanded automated CIS controls to 82 (55% coverage)

### Fixed
- Handle null `Get-AdminAuditLogConfig` response in Compliance collector

## [0.6.0] - 2026-03-11

### Added
- Multi-framework security scanner with SOC 2 support (13 frameworks total)
- XLSX compliance matrix export (requires ImportExcel module)
- Standardized collector output with CheckId sub-numbering and Info status
- `-SkipDLP` parameter to skip Purview connection

### Changed
- Report UX overhaul: NoBranding switch, donut chart fixes, Teams license skip
- App Registration provisioning scripts moved to `Setup/`
- README restructured into focused documentation files

### Fixed
- Detect missing modules based on selected sections
- Validate wizard output folder to reject UPN and invalid paths

## [0.5.0] - 2026-03-10

### Added
- Security dashboard with Secure Score visualization and Defender controls
- SVG donut charts, horizontal bar charts, and toggle visibility
- Compact chip grid replacing collector status tables

### Changed
- Report UI overhaul with dashboards, hero summary, Inter font
- Restyled Security dashboard to match report layout pattern

### Fixed
- Hybrid sync health shows OFF when sync is disabled
- Dark mode link color readability
- Null-safe compliance policy lookup and ScubaGear error hints

## [0.4.0] - 2026-03-09

### Added
- Light/dark mode with floating toggle, auto-detection, and localStorage persistence
- Connection transparency showing service connection status
- Cloud environment auto-detection (commercial, GCC, GCC High, DoD)
- Device code authentication flow for headless environments
- Tenant-aware output folder naming

### Fixed
- ScubaGear wrong-tenant auth
- Logo visibility in dark mode

## [0.3.0] - 2026-03-08

### Added
- Initial release of M365 Assess
- 8 assessment sections: Tenant, Identity, Licensing, Email, Intune, Security, Collaboration, Hybrid
- Self-contained HTML report with cover page and branding
- CSV export for all collectors
- Interactive wizard for section selection and authentication
- ScubaGear integration for CISA baseline scanning
- Inventory section (opt-in) for M&A due diligence
