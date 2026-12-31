# Finding your way around the redesigned report

**Briefing** opens with **Top priority**, which recommends where to begin. Expand a group under **Where to start** to read the evidence or plan the work. **Assessment overview** and **What was collected** follow with the pass rates and scope.

New to the report? Select **How to use** in the header. It covers where to start, what each page is for and how to read the results.

To help a customer get started, use **Export → Client summary**. This PDF or HTML file of about two pages has the top priorities and next steps. For totals without names, use **Export → Executive summary**. This separate one-page PDF or HTML file includes aggregate results, recognized priority areas and coverage limits. It leaves out tenant names, individual findings, notes and source files. Review it before sharing.

The header shows **Partial assessment** and the sections that ran when a standard section was omitted. Select it to see what was left out. For Full reports, the footer shows **Source records embedded**. **Lightweight** in the title means the source files stay separate. Both modes contain sensitive assessment data. Open **Export** to see what a saved copy includes.

**Full is the default.** It bundles approved CSV records and available workbook and bridge JSON exports into the HTML. Use it for offline investigation. Keep the file and every copy of it private.

**Lightweight** shows the same findings, scores and controls. Source records and companion files stay separate. Under **Details → Source tables**, choose the original CSV to inspect its records locally. Findings and evidence can still identify people or the tenant. Neither mode redacts or encrypts your data.

```powershell
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'
Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ReportMode Lightweight
```

In the interactive wizard, toggle **Lightweight report** under Report Options. Compact Report controls the starting view independently. Existing HTML files keep their original interface. See the [legacy walkthrough](REPORT-USER-GUIDE.md) for earlier reports.

Open the HTML in a browser. The report works offline. A link to external guidance, a separate workbook or a source CSV can require another file or network access. Treat all assessment files and copied evidence as sensitive.

## Where did it go?

The menu has five entries: **Briefing**, **Findings**, **Tenant**, **Compliance** and **Changes**. **Actions** is a tab on **Findings**. **Tenant** opens a list with **Conditional Access**, **SharePoint**, **Inventory**, **Outside access**, **Value Opportunity** and **Secure Score**, or shows the page itself when the run has only one of them. **Details** is the clipboard icon beside **Export**. Pages that this run has no data for are left out.

| In the legacy report | In the redesigned report | What to do there |
|---|---|---|
| Posture, executive summary and What to do first | **Briefing** | Review the leading recommendation, open checks and assessment results. |
| Security Risk, Compliance Readiness and Microsoft Secure Score | **Briefing → Scope and scores** | Inspect the checks behind a rate and the available Secure Score history. |
| Posture tiles, domains and critical exposures | **Briefing → Areas and domains** or **Critical exposure checklist** | Follow a count to the checks it represents. |
| Compromise indicators | **Briefing → Review indicators** | Inspect hunt results, event samples and limitations when collected. |
| Remediation Action Plan and roadmap | **Findings → Actions → Roadmap** or **List** | Assign work, record tickets and adjust timing. |
| Edit mode, hide and restore | **Actions → Display edits** and **Hidden findings** | Control visibility and restore content. |
| Assessor decisions | **Actions → Decisions** and **Details → Decisions** | Review decisions, edit eligible ones in Actions and download them for regeneration. |
| Findings table | **Findings** | Search, filter, sort, choose columns and export matching results. |
| Finding detail and evidence | Open a result in **Findings** | Switch among **Finding**, **Evidence**, **Mappings** and **History**. |
| Conditional Access policy inventory | **Tenant → Conditional Access** | Compare coverage, review assignments by user, trace exceptions and preview report-only policies. |
| SharePoint sharing and site evidence | [**Tenant → SharePoint**](SHAREPOINT-REVIEW.md) | Inspect observed access paths, audience, data gaps and owner tasks. |
| Users, groups, devices, mailboxes and other collected objects | **Tenant → Inventory** | Browse each collected object type, filter by quick signals, review accounts and record a decision per account. |
| Value Opportunity (reports before version 2) | **Tenant → Value Opportunity** | See which licensed features are in use, where to start, which paid seats to review and when subscriptions end. |
| Compliance Overview and cross-reference matrix | **Compliance** | Choose a framework, inspect its profiles and controls or compare standards. |
| Baseline drift and assessment trend | **Changes** | Review old and new observations, changed decisions and available snapshots. |
| Coverage, errors and missing permissions | **Details → Collection** and **Permissions** | Investigate skipped, failed or partial collection and missing permissions. |
| Organization profile, identity KPIs and workload inventory | **Details → Tenant overview** | Inspect tenant, MFA, SSPR and workload details where collected. Licenses and admin roles are in **Inventory**. A Lightweight report also lists them here until you attach the original file. |
| Appendix and collector tables | **Details → Source tables** | Locate original records and export a filtered table. |
| Provenance and run metadata | **Details → Run details** | Inspect run details and verify selected files against the original manifest. |
| Save, finalize, downloads and print | **Export** | Choose a client summary, an executive summary, a full report as a PDF or to share, a working copy, or the findings as a PDF or CSV. |

## Review Conditional Access

**Policy status** shows the recorded inventory. The enabled total includes policies with exclusions. Previewing report-only policies leaves these counts unchanged. **Accounts matching filters** shows the selected accounts in two ways. Members and guests describe account type. Admins and non-admins describe role assignments. A guest admin counts once in each breakdown. The summary lists any unknown types or unverified admin statuses separately. Identity assignments and sign-in conditions can narrow the coverage results further.

Open **Conditional Access** after a new Entra assessment. A Full report includes the policy details. A Lightweight report verifies the original `05-Conditional-Access.csv` locally before using it. Older files that lack the `PolicyDetails` column can show names and states only. Treat these records as sensitive. Names may include user principal names, groups, roles, apps and locations. When a name lookup is unavailable, the ID remains visible.

1. In **Coverage**, select a modern sign-in control or a legacy client to open its explanation. Choose an identity assignment, app, platform, sign-in risk, user risk or location to narrow the comparison.
2. In **Exclusions**, look for another policy requiring the same control for each excluded assignment. For example, an account excluded from a legacy block may have a separate block for ActiveSync alone. Select **Trace this exception** and check **Other legacy** as well.
3. In **Potential overlaps**, focus on one policy to compare it with others. A matching block takes precedence. Otherwise each applicable policy must be satisfied. An OR choice applies within its own policy. Expand both policies to compare conditions and sessions. [Microsoft's policy evaluation guide](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-policies) explains the order.
4. Use **Preview report-only as enabled** to compare a proposed rollout. The preview is local and leaves tenant settings, recorded findings and scores unchanged. **Policies** includes disabled policies for reference.

**Modern client coverage** counts each account once per control for Browser and Mobile & desktop. An account is covered when at least one applicable policy requires that control across the selected scope. For example, someone excluded from staff MFA can still be covered by an administrator MFA policy. The session row counts any recorded session control. The authentication strength row counts any required strength.

Select a count to inspect the accounts, starting with **Not covered** when there are gaps. Search by name, sign-in address or ID. Expand **Why this result?** to see which policies include or exclude the account and why. Choose the account name to see its groups, roles and assignments.

- **Not covered** includes exclusions without an alternative requirement, users outside the assignment, optional grants and policies that do not enforce the control.
- **Conditional** means a narrower condition such as an app or risk level limits the requirement. Narrow the scope above the grid to check a particular scenario.
- **Needs verification** identifies unresolved assignments or incomplete evidence. The report keeps these accounts separate from known gaps.
- **Access blocked** identifies accounts with a block across the selected scope. Check the **Block access** row for that count. Allowing modern clients can be intentional.

Without a directory snapshot the modern grid shows the broadest policy scope for each control. A dash means no matching requirement was found. Under **Policies**, expand a row for the complete assignments and conditions or choose **View users** to inspect the audience.

**Is basic authentication blocked?** shows Exchange ActiveSync and other legacy clients separately. Select one to see account names and reasons. The report counts an account once per client. It first looks for a direct block, then checks whether a mandatory requirement would prevent basic authentication. [Microsoft’s client-app guidance](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-conditions#client-apps) explains why basic authentication cannot complete MFA or pass device state. Conditional or unresolved results are outside the confirmed block count. **No block found** does not mean sign-in will succeed. Disabled accounts are marked and included in the snapshot. Without a user snapshot, the report shows policy scope only.

**Coverage**, **By user**, **By policy** and **Simulate** share the account filters below the tabs. Changing any filter updates counts, searches, user lists and simulation results. Your choices follow you between Conditional Access tabs and reset when you reload the report.

- Choose **Members only**, **Guests only** or **Both**. The report uses the directory’s recorded `UserType`. **Both** is the default and includes accounts with an unknown type. They are marked **Type unknown**. Selecting guests filters the directory view. Policies targeting specific external tenants or guest subtypes can still require verification.
- Under **Admin status**, choose **Admins only**, **Non-admins only** or **Both** (default). An admin holds at least one active tenant-wide Entra directory role, directly or through a group. This includes read-only and custom roles, even when no policy targets the role. Each user counts once. Eligible roles awaiting activation and assignments scoped to an app or administrative unit do not count.
- **Include disabled accounts** is off by default. Accounts with an unknown enabled state stay in scope. To check guest admins, select **Guests only** and **Admins only**. Turn on **Include disabled accounts** to include disabled guests with active roles.

Open **By user** to see each active role and how the user received it. If the snapshot lacks a complete role inventory, the report keeps confirmed admins and marks unverified accounts **Admin status unknown**. Only **Both** includes these unverified accounts. Run a new **Identity** assessment to refresh the inventory, especially for older snapshots.

The report flags partially collected directories. Counts describe configured policy requirements. Actual sign-ins depend on runtime conditions. App suites, network ranges and service dependencies are not expanded. Validate important scenarios with [Entra What If](https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool) before changing policies, especially emergency access.

**Review exclusions** in a finding means the policy exists and requires verification. **Review scope and exclusions** also indicates other limits. The original control severity and verification priority remain visible. Open **Evidence** for the specific exclusions. An independent check for confirmed privileged-account exclusions can still flag a risk.

### Check a specific user

Run the **Identity** section with this version. A Full report embeds the directory snapshot. For a Lightweight report, choose the original `05-Conditional-Access.csv` and then `05b-CA-User-Assignments.csv` under **By user**. The report checks both files against this run’s hashes. The new CSV and Full HTML contain names, sign-in addresses, account state, IDs, directory role assignments and group memberships. Protect them as directory data. Searches and selections stay in the open report.

1. Choose **By user** and search by name, sign-in address or object ID. You can also select **Review this user** on an individual exclusion. Confirm the address and object ID if names are similar.
2. Check the included and excluded paths on each enabled policy. **In scope** means the identity matches. **Excluded** takes precedence within that policy only. **Not targeted** means there is no matching inclusion. **Needs verification** flags an unresolved assignment that could change the result. Expand a policy to see the resource, client, risk and other conditions. Disabled and report-only policies appear separately by default.
3. Select **View control coverage** to compare requirements across clients for this user. For example, if a group excludes the user from the staff MFA policy, check whether a role-based MFA policy covers the same apps and clients.

The snapshot uses [transitive group membership](https://learn.microsoft.com/en-us/graph/api/group-list-transitivemembers?view=graph-rest-1.0) for groups referenced by policies and groups granting an active tenant-wide role. It shows the matching group without the chain of nested groups. The **Admin status** filter uses [active directory role assignments](https://learn.microsoft.com/en-us/graph/api/rbacapplication-list-roleassignments?view=graph-rest-1.0) at collection time. A policy that targets a specific role still requires that role. [Microsoft’s assignment guidance](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-users-groups) describes which built-in roles a policy can target. Restricted membership reads and guest or external-user criteria may need verification. Changes after collection, including role activation, require a fresh assessment.

### Check a specific policy

Open **By policy** and choose a policy, or expand a policy under **By user** and select **View users for this policy**. Both directions use the same directory snapshot. **Policy enabled** describes the policy state. **User excluded** describes that user’s assignment. A report-only or disabled policy shows who it would include or exclude if enabled.

Use **In scope**, **Excluded**, **Needs verification** or **Not targeted** to filter the directory, then search by name, sign-in address or ID. The same account setting applies to the assignment counts and the other coverage breakdown. Select a name to review that user’s other policies. **Back to users** restores the list and its filters. App, platform and location exclusions limit sign-in scenarios and do not remove a person from the directory.

For excluded users, compare the other policies that require the same controls. The comparison always uses enabled policies, even if report-only preview is on elsewhere.

| Other coverage | What to check |
| --- | --- |
| **Covered** | Each modeled control and client has a matching requirement across the selected policy’s scope. Different policies can cover different controls or clients. |
| **Partial** | A narrower scope or a missing requirement leaves a difference. For example, a second legacy block may cover ActiveSync alone. |
| **No equivalent** | No matching requirement was found. Other protections can still apply. Expand the comparison to check optional grants, inactive policies and exclusions. |
| **Needs verification** | An assignment, policy condition, session setting or evidence gap prevents a conclusion. |

The comparison follows [Microsoft’s grant control rules](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-grant). For example, allowing MFA or a compliant device does not guarantee MFA. The comparison uses recorded app IDs and does not combine narrower app scopes or infer network overlap. Validate a specific sign-in with [Entra What If](https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool).

### Simulate a policy change

Open **Conditional Access → Simulate** or start from **By policy** or **Exclusions**. Select an enabled policy and choose **Disable policy** or **Remove an exclusion**. Each preview starts from the recorded snapshot and changes one setting in memory. It sends no Graph requests and leaves the original findings, scores and tenant configuration intact.

Choose an impact count to filter the list. Search for an account, then open **Compare before and after** to see requirements by client and the other policies evaluated. Selecting the user’s name opens their recorded assignments. When you turn on **Include disabled accounts**, the simulation marks those accounts and evaluates them as if reactivated. Changing the setting keeps the selected policy and simulated change.

| Result | Interpretation |
| --- | --- |
| **Gains coverage** or **Loses coverage** | At least one requirement has no matching alternative in the modeled scope. A gained block can prevent access. A lost control does not guarantee access. |
| **Already covered** or **Still covered** | The policy assignment changes, but other enabled policies supply the modeled requirements. |
| **No change** | The user remains outside the change, for example because another exclusion still matches. |
| **Needs verification** | Evidence or scope is inconclusive. Verify group or role membership, guest criteria, narrower policies and overlapping locations as appropriate. |

For app, platform or location exclusions, results refer to sign-ins within the removed exclusion. For legacy clients the preview models basic authentication and names the policy causing a block. An explicit block may disappear while a mandatory MFA or device requirement still prevents basic authentication. **By policy** compares the configured controls themselves.

Use a current snapshot and check representative sign-ins with [Entra What If](https://learn.microsoft.com/en-us/entra/identity/conditional-access/what-if-tool), especially for emergency access. The preview cannot predict live risk, device state, network membership, service dependencies or changes after collection.

## Browse the inventory and review accounts

Open **Inventory** to browse what the assessment collected: users, groups, Teams, devices, mailboxes, SharePoint sites, OneDrive accounts, app registrations, enterprise apps, admin role assignments, mailbox access, licenses, [outside access](#see-who-outside-has-access) and [outside activity](RUN.md#outside-activity) (mail and files that reached people outside). Each tab reads one source table. Search, filter with the count tiles and the drop-down lists, sort by any column, drag a header's right edge to resize it (double-click resets), choose columns and export the matching rows. Select a name to see every recorded field and a link to the original source record.

The tables come from the source CSVs, so they appear in a **Full** report. A **Lightweight** report asks you to choose the original CSV and verifies it locally against the recorded hash. Most tabs need the opt-in Inventory section: run with `-Section Inventory` (or `All`). Devices come from Intune, app registrations and admin roles from Identity, licenses from Licensing and outside activity from Email.

**Users** is an account review. It joins `27-User-Inventory.csv` with the MFA report, admin roles and Intune devices and flags accounts that need a look:

| Signal | Meaning |
|---|---|
| No sign-in 30–59 / 60–89 / 90–179 / 180–364 / 365+ days | Enabled account whose last interactive or non-interactive sign-in falls in that band. Severity rises with each band. **Flag inactivity from** (default 90 days) sets which bands count as needing review |
| Never signed in | Enabled account created more than 30 days before collection with no recorded sign-in |
| Admin without MFA | Account with a directory role and no registered MFA method |
| Disabled with admin roles / licenses / managed devices | Disabled account that still holds a directory role, consumes licenses or owns Intune devices |
| Invitation not accepted | Guest invited more than 30 days before collection who has not redeemed the invitation |

The review card has one row per question, and each tile filters the table to the accounts it counts. **Last sign-in** splits enabled accounts into the bands above. **Access** counts admins and members without MFA, admin role holders, unlicensed members, guests and open invitations. **Clean-up** shows how many disabled accounts are fully cleaned up (no licenses, roles or devices) and how many still hold something, which is the evidence to check after an offboarding or a change of IT provider. **Guests from outside organizations** lists guest accounts by home domain with how many are inactive, so a former provider's leftover guests stand out; the **Guest organization** filter lists them. A tile marked **Not loaded** depends on a source this report doesn't contain, which is not the same as zero.

Above the table, switch between **Needs review** and **All accounts**. A selected tile appears next to the switch, where you can remove it.

Dates are measured from the collection time, not from when you open the report. Sign-in activity needs `AuditLog.Read.All` and Microsoft Entra ID P1. Without it the report says so and shows no inactivity signals instead of guessing. Signals are prompts: break-glass, service, shared and resource accounts often look inactive by design.

Set a **Decision** (Keep, Disable, Remove or Investigate) and an optional note for each account. Decisions stay in the open report until you save a working copy from **Export**. **Full report to share** leaves them out. **Export matching rows** includes the signals, decision, note and object ID, ready to hand to whoever makes the change. The report never changes the tenant.

The **Reach** column tags what makes an account matter: its admin role, **Password only**, forwards outside, and how many mailboxes it can open. Sort the column to bring accounts with the most tags to the top. Select a name to see everything the account reaches in one place: directory roles, mailboxes it can open or send as, groups and teams it owns, its devices, whether on-premises Active Directory controls it and how it signs in. Each line opens exactly the records behind it.

### See what an app can do

**Inventory → Enterprise apps** shows the highest access of each app in words, with the permission behind it. Colors go from red (could take over the tenant or lock everyone out) to orange (can change everyone's mail, chats or files, or send mail as anyone) and yellow (can read them), and each color has a label. Select an app to see every permission by level and what each dangerous one allows. The levels follow `controls/tier0-permissions.json`. Exchange can limit an app to some mailboxes. The report does not read that limit, so it shows the permission as granted. The findings about app permissions use the same colors and words.

### See which AI agents have access

Agents made with Copilot Studio, Azure AI Foundry and other tools can have their own identity in Entra ID. **Tenant → AI agents** lists them when the tenant has any. Each row shows what the agent can reach, who is responsible, the blueprint it is made from, when it was created, its last recorded sign-in and whether it is turned on. The tiles count the agents that need a look:

- **No person responsible**: no sponsor, and no owner who is a person. Microsoft requires at least one sponsor for each agent. An app that owns an agent does not count.
- **High access**: the agent holds an admin role or a strong app permission, or its blueprint holds one. An agent can inherit what its blueprint holds, and the report does not read whether it does.
- **Blueprint from outside**: another organization publishes the template of the agent.
- **Created in the last 30 days** and **Last sign-in over 90 days ago**. An agent without a recorded sign-in is not counted as unused, because a missing record is not proof.

The list needs no permission beyond the ones that the app inventory already has. The columns are in `06b-Enterprise-Apps.csv` and start with `Agent`. What a Copilot Studio agent says or does is not in this report.

### See who outside has access

**Inventory → Outside access** answers who outside the organization has a way in, and whether a former provider is really gone. It has one row per outside party, grouped by mail domain or by the publisher's tenant, and joins every way in that the run found:

- guest accounts, and accounts named after the party
- enterprise apps with what their permissions allow, and partner groups (GDAP and legacy delegated admin)
- mail forwards, mail connectors and spam filter exceptions
- addresses that receive tenant notices, alerts or copies of outbound mail
- cross-tenant access settings and files shared or opened

Each party shows its highest access, a bar from the first to the last recorded date, and when it was last used. Select its name to see each way in with its own dates and a link to the record or finding. The reason stands under the label, with the guest, app or partner group behind it and the permission by name:

| Label | What it means |
|---|---|
| **Administers the tenant** | It holds a directory role today that can change something. A role that only reads, such as Global Reader, counts as **Limited access**. |
| **Could take over the tenant** | It holds no admin role, but an app has a permission that is a known way to get control, such as `RoleManagement.ReadWrite.Directory`. Some of these also need a certain setting or group. |
| **Could lock everyone out** | An app can block or delete accounts, or change Conditional Access. |
| **Reaches mail, chats or files** | An app can read or change everyone's mail, Teams chats, notebooks or files, or send mail as anyone, or mail is forwarded to the party. |
| **Limited access** | None of the above. An app that only acts for signed-in users never goes beyond the rights of the person who signed in. |
| **Contact only** | It only receives notices, or its mail skips the spam filter. |

An app that is turned off counts as **Limited access**. When every such role is eligible, the row says that someone has to activate it first. Vendors that only share a developer, tunnel or hosting service stay apart, even when their apps list the same address. A match by account name is only a hint, and the row says so. Domains of free mail services are grouped as **Personal mail accounts**, because their users have nothing in common.

Mark each party **Current**, **Former** or **Unknown** and add a note. Parties marked **Former** fill a **Removal list** with every item they still hold and what to do about it, ready to export. Marks stay in the open report until you save a working copy, and **Full report to share** leaves them out.

Partner groups, connectors and allow-list entries have no dates in Microsoft 365, so the page shows **Not recorded** instead of guessing. Run the Tenant, Identity, Email, Security and Inventory sections for the full picture. The page names what is missing.

## See which licensed features are in use

**Tenant → Value Opportunity** covers 30 features that a license adds, such as Conditional Access, Safe Links, Insider Risk Management and Microsoft 365 Copilot. It appears when a run includes the optional Value Opportunity section. `-Comprehensive` includes it.

| Result | Meaning |
|---|---|
| **In use** | The feature is turned on. |
| **Partly set up** | It covers part of the tenant, or a policy only runs in report-only or simulation mode. |
| **Not in use** | A complete read shows that it is not turned on. |
| **Not verified** | Nothing in this run answers the question. The page says what is missing or where to look. |

**Start here** shows up to six features that are in your licenses and not in use, with the lowest effort first. When a feature needs another one first, the card says so. **All licensed features** shows what decided each result, with a link to the check or the source table. **Needs another license** is closed until you open it.

The page says whether a feature is used, not how well it is configured. A feature can be in use and still have failed checks on **Findings**. It reads what the other sections collected, so run it together with them. A run with only `-Section ValueOpportunity` leaves every feature **Not verified**.

Defender for Endpoint is **In use** when Secure Score lists recommendations for onboarded devices. Without them it stays **Not verified**, because a tenant can turn that data off. Microsoft Graph does not show whether apps are connected to Defender for Cloud Apps, or which accounts are tagged as priority accounts, so those two results are **Not verified** unless other data settles them. Device management is only **Partly set up** when no enrolled device synced in the last 30 days, or when more than half of the devices are not compliant. It also says when Defender for Endpoint sees more devices than Intune manages.

Four features are always **Not verified**, because the assessment does not read them: Attack Simulation Training, Insider Risk Management, eDiscovery (Premium) and Windows Autopatch. The page says where to look in the portal. Some others depend on what the license does by itself:

- **Audit (Premium)** keeps the main records for one year without setup. It is **Partly set up** until you add an audit retention policy of your own.
- **Defender for Identity** is **In use** when Secure Score lists items that sensors report.
- **Microsoft 365 Copilot** is **In use** when at least half of the people with a license used it in the last 28 days.
- **Privileged Access Management** is **In use** when a task has an approval policy. The switch alone does nothing.
- **Remote Help** can stay **Not verified**: in our tests, Microsoft Graph did not give the setting to an app registration.

### Seats, renewal dates and active users

The same page has three short tables about the licenses themselves:

- **Seats to review** counts paid seats per product that are not assigned, that belong to a disabled account, that belong to an account with no sign-in for 90 days, or that another product of the same account already includes. Each number opens those accounts in **Inventory**. These are seats to review, not savings: a shared mailbox, a service account or someone on leave can need the license. The page has no prices, because Microsoft Graph does not give them. Free, trial and self-service products are left out and named, and so are products that have only suspended seats.
- **Renewal and end dates** lists each subscription with the date on which it moves on unless it is renewed. A product with several subscriptions has several rows. A trial is marked, and a feature that only a trial supplies says so in its row. Graph does not say whether a subscription renews by itself.
- **Active users** counts how many people used Exchange, Teams, SharePoint, OneDrive and Microsoft 365 Copilot in the last month. The number of users next to it is Microsoft's own count for the service, and it can differ from the licenses in the tenant. Microsoft offers these counts in the global cloud only.

The account columns need the Inventory section, and the sign-in column needs Microsoft Entra ID P1. When something was not collected, the page says which part is missing.

## See Microsoft's items for devices and Active Directory

**Tenant → Secure Score** lists the Microsoft Secure Score items for two places that this tool does not check itself: on-premises Active Directory, from Defender for Identity, and devices, from Defender for Endpoint. Each item shows the points you can still gain, and for devices how many are exposed. The page needs no extra permission or section. It is left out when Microsoft has no such items for the tenant and agrees with every finding.

These items are Microsoft's measurement. They are separate from **Findings**, the pass rates and the action plan. An item with 0 points can also be one that does not apply to you, and Microsoft updates the score up to a day late. Every collected item, cloud settings included, is in `17-Improvement-Actions.csv` with its title, category, maximum points, user impact, cost, threats, fix and link.

For cloud settings, Secure Score and this assessment often look at the same thing. A finding then shows Microsoft's answer on its **Evidence** tab. When the two disagree, the finding says so at the top, and **Tenant → Secure Score** lists it under **Different answers**. One of the two is wrong or measures something else, so check the setting before you act. Some differences have a known reason, which the finding explains. Microsoft's answer never changes a result.

## How Briefing chooses priorities

Briefing uses the first lane with visible open work, starting with **Now**, then **Next**, then **Later**. Moving or hiding a check and recording an active decision can change the list. The underlying observations and scores stay intact. Exposures and potential signs of compromise have no lane, so they always take part in the ranking.

**Top priority** shows the checks behind the recommendation. The review button expands the first priority and scrolls to its checks. If you’ve hidden **Where to start**, it opens the first finding with **Next** available for related checks.

The chart counts visible open checks in the first active lane. Select the center to expand that list or a segment to see **Failed checks**, **Warnings** or **Manual reviews**. Select it again to close the list. **View action plan** includes visible open checks across all three timings. **Assessment overview** covers the entire assessment.

Related checks across workloads share one priority, such as administrator access, sign-in protection or application permissions and consent. Checks outside a recognized area stay grouped by domain and base check ID. The highest-ranked group supplies the headline.

**Phishing-resistant sign-in** groups checks for administrator MFA, text, phone and email codes, Microsoft Authenticator protections and system-preferred MFA. The guidance names weak methods that are still on. If a risky sign-in or risky user policy passes, the report explains what it protects against and what phishing risks remain.

Configuration checks, exposures and potential signs of compromise share one ranked list. Each topic is one group, and the most critical group comes first whatever kind of evidence raised it.

**Exposures** are risks that no single check shows, such as accounts that can sign in with only a password or accounts exempt from the legacy sign-in block that also lack MFA. They also show what already left: mail delivered to outside forwards, files used through links that work for anyone, eDiscovery exports, and outside apps that can read everyone's mail, chats or files and signed in lately. Others name who can open many mailboxes, which outside parties can administer the tenant, and devices assigned to accounts nobody uses. When at least half of the devices are not compliant and no sign-in policy depends on it, the exposure names the compliance settings that fail most, and it is high when three in four devices fail. The report finds them by reading results from several collectors together. An exposure joins the area it affects and can raise that group's severity. Expand the group for **What to do**, the accounts, mailboxes or devices involved with the reason each is listed, and **How we know**, which lists the facts. Each fact links to its finding, or opens **Inventory** with only the records it counts. **Show all users** (or mailboxes, devices and so on) returns to the full list. **Proven** means every fact was read in this run. **Likely** means part of the data was missing, and the note says which part. Lightweight reports don't embed the source records, so they show no exposures.

**Potential signs of compromise** groups the flagged [compromise hunt](COMPROMISE-HUNT.md) checks. They are leads to confirm, not proof, and rank by severity like any other group. They stay out of the scores, the open check counts and the action plan. **Review indicators** opens the events behind them.

**Where to start** lists three groups. When more than three groups are critical, it grows to four or five. **Also found** opens any exposure, email record group or potential sign of compromise that ranked lower. Those rows have no number because other topics can rank between them. The executive summary names those topics in one line. Email records are grouped across timings, so a group may include **Next** or **Later** checks outside the chart. Expand a group and select **Plan these checks** to work on just that group. **Show full plan** clears the selection. The critical checks below the groups count only open checks in the featured lane.

**Coming up**, below that list, shows what Microsoft switches off soon and what it affects in this tenant, such as apps that use Exchange Web Services and devices that send mail with only a password. An entry appears when a check found something, or could not read it. The dates change no score and no ranking. The day under **Date checked** says when the date was last compared with Microsoft's announcement, so for an older report look at the announcement too.

**How was this ranked?** explains the ranking. The report compares the highest severity in each group. At that severity, a measured failure or warning takes precedence over manual review alone. It then considers, in order, a measured check on the critical exposure list, the number of distinct failed or warning checks and exposures, Tier 0 app permissions, and a failure before a warning. Repeated observations of one base check count once. A stable group ID resolves exact ties. Email records follow the same order, whatever their timing in the action plan.

## Trace a priority to its evidence

1. Start in **Briefing**. **What was collected** groups each section as collected, partly collected, not collected, not licensed or not in this run. Select **View collection details** to open **Details → Collection**, which names every missing or limited data source with the reason. Also check unavailable results and any source exclusions. **Review permissions** shows missing access. An unavailable check cannot establish a pass.
2. Expand a priority or select a chart count to review its checks in **Briefing**. Select an area or a score to open a focused list in **Findings**. **Reset filters** clears search and filters within that set. **Show all findings** leaves the set. Use **Columns** to reveal identifiers or framework mappings and reset sorting.
3. Open a finding. Compare **Current** and **Recommended**, then read the suggested steps. **About this check** includes background and any configuration guidance for checks outside the open queue. Use **Previous** and **Next** to inspect adjacent results. **Copy ticket** prepares text for your tracker. It creates no ticket.
4. Select **Evidence**. For recognized application grants, use **Compare** to see shared and distinct rights or **By app** to inspect each full list. For administrator MFA, related role and registration records require unambiguous matches in available same-run data. **How this check works** describes the collector's design. Only **Recorded details** represents collection metadata supplied with this observation. A missing raw record has no raw-data panel.
5. Follow the source filename and record number to **Details → Source tables**. Record numbers identify positions in the original table. Sorting does not renumber them. When prompted, choose the original CSV for local verification. If the run lacks the required identity, headers or hash, consult the preserved assessment folder.
6. Open **Mappings** to inspect related controls. Open **History** to see a verified baseline match, when available. Use browser **Back** to return to the previous view.

**Finding a specific result.** Press **Ctrl+K**, **Command+K** or **/** outside a text field. Use the arrow keys and **Enter** to open a result and **Esc** to dismiss the dialog. Use **Copy link** for a particular occurrence of a repeated check. A local file link depends on the report's location. Share the check ID and record reference with someone opening a different copy.

**Tracing a control.** In **Findings**, the **Controls** column shows one framework and control ID per finding. The additional count includes distinct framework and control pairs. Filter by framework or search for a code to bring it into view. Select the preview to open **Mappings** with that framework and code first. The findings CSV retains the complete control field. Use **Compliance → Export mappings** for individual rows with framework IDs.

## Read scores and changes

- **Observed pass rate** shows the percentage of Pass results among Pass, Fail and Warning. **Pass rate with reviews** also counts manual reviews in the total. With two passes, one failure, one warning and one review, the rates are 50% and 40%. **Scope and scores** adds **Pass rate with unlicensed checks** when the tenant lacks a license for some checks. It counts them as not passed, so the difference shows how much licensing holds the rate back. Empty denominators have no rate. Informational results, unassessed checks and indicators are excluded.
- A valid decision can reduce open work while the measured result and both rates stay unchanged. A hidden result still counts. **Critical exposure checklist** is a curated set covering multiple severities and can include passing and unassessed results.
- **Review indicators** is separate from configuration scores. Check collection status and sample limits before drawing conclusions. See [Compromise hunt](COMPROMISE-HUNT.md) for the original outputs.
- In **Compliance**, **Compare frameworks** lists every framework. Tick the ones you want side by side and choose **Selected**. Select a framework’s name to open it under **By framework**. A single check can contribute several mapping rows. Profile memberships can overlap. Each framework can cover a different population. Inspect controls and supporting evidence before making any compliance claim.
- **Device baselines**, the third tab on **Compliance**, appears when a run includes Intune. It scores your assigned Intune policies against the CIS benchmarks for Windows 11, Defender Antivirus, Edge and Office. Select a count to list its settings. See [Device baselines](COMPLIANCE.md#device-baselines) for what the scores mean.
- **Changes** separates baseline differences from aggregate trends. A named comparison uses `-CompareBaseline`. Automatic comparison uses `-AutoBaseline`. Trend display uses `-IncludeTrend` and requires multiple saved assessments. A trend alone cannot establish what happened to an individual finding. A missing comparison and a comparison with zero changes are different outcomes.
- **Changes → Accounts, access and devices** lists admin roles, apps with access, mailbox forwarding, mail connectors, cross-tenant access, mailbox access, accounts and devices that were added, changed or removed since the baseline, most important first. A list that was not read in full in both runs is not compared, and the page names it. Baselines saved by v3.4.0 and earlier do not have these lists.

## Plan work and record decisions

**Findings → Actions** opens the **Roadmap**. Choose a task title to see the recommended change, verification steps and timing menu. Drag an individual task between **Now**, **Next** and **Later**, or use the menu with the keyboard. Choose **Edit plan** to assign an owner, add a ticket or record a decision. You can also open **Plan or record decision** from a finding.

Each lane starts with six groups. **Show more** adds up to 25 groups to just that lane. Select a lane heading to open its **List**. **Select all matching** and **Export plan CSV** include every matching check in the visible lanes, including groups beyond the first six. Check the selected count before applying bulk changes. Use **All findings** to include results outside the open queue.

**Planning is local.** Add an owner, ticket or notes, then save a working copy before leaving. The report makes no tenant changes. Use **Hidden findings** to restore individual results or **Display edits → Restore all** to undo visibility changes. Hiding is unsuitable for redaction.

For an eligible Fail or Warning, **Accept risk** records the decision against the observed value. **Manual attestation** applies to an eligible Review. Supply approver, justification, evidence reference and UTC approval and expiry times. Check the state again after expiry or a new assessment.

To carry decisions forward, select **Actions → Decisions → Download decisions**. Preserve `_Assessment-Decisions.json` and pass its path with `-AssessmentDecisionsPath` for the same tenant. Review expired, unmatched and changed observations after regeneration. Keep a working copy for assignments and draft notes. See [Assessor decisions](ASSESSOR-DECISIONS.md) for validation rules.

## Choose the right output

Select **Export** in the header. Each row says what the file is for and what it contains.

| Goal | In **Export** | What to check |
|---|---|---|
| Tell a client what to do first | **Client summary** · Print / PDF or HTML | About two pages: the same top priorities as the **Briefing**, each with what was found, why it matters and what to do, then the next steps. Follows your timing changes and hidden findings. Names the company and the checks, but no accounts or observed values. Send it with the full report. |
| Present totals without names | **Executive summary** · Print / PDF or HTML | One page of totals, priority areas and coverage limits. No company, account or finding names. |
| Give someone a document to read from front to back | **Full PDF report** · Print / PDF | One long document, about a page for every check: how to read it, the priorities, the action plan, every check with its evidence and fix, the tenant details, results by framework, terms in plain words and an index. Every check has a number that the other parts refer to, and the top of each page shows where you are. Lists stop after 100 rows and say so. Follows your timing changes and hidden findings, and leaves out owners, tickets and notes. Names accounts and evidence, so treat it as private. |
| Deliver the whole report | **Full report to share** · HTML | Keeps decisions, timing changes and hidden items. Leaves out owners, tickets, notes, account reviews, SharePoint tasks and your display settings. Hidden findings, evidence and embedded source records remain recoverable, so treat it as private. |
| Resume work later | **Working copy** · Save working copy | Keeps everything, including notes. Open the downloaded file to continue. **Unsaved changes** shows when there is something to save. |
| Print the findings or save a PDF | **Findings** · Print / PDF | Opens the browser's print window, where you can choose **Save as PDF**. Open checks print in full in the order to fix them, and the rest are listed in a table. **PDF options** adds full detail for every check, or framework controls. |
| Analyze findings in a spreadsheet | **Findings** · CSV | Result, severity, controls, current and recommended values, and the fix. On the **Findings** page with a filter active, choose **Current filter** or **All findings**. |
| Hand off tasks | **Action plan** · CSV | Every open check by timing, with owners, tickets and notes. To export only some tasks, use **Actions → Export plan CSV**. |
| Get the framework workbook | **Compliance workbook** · Excel | The original file from the run. Report edits do not change it. |
| Feed another tool | **Assessment data** · JSON | The original results from the run. |

Hidden findings are left out of the PDF and CSV files. Restore them in **Actions** to include them. **Compliance**, **Changes** and **Details → Source tables** have their own exports for controls, changes and source rows.

Exported files start with the company name and end with the assessment date, such as `Contoso-Findings-2026-12-22.csv`. The executive summary leaves the name out.

**Which report file is which?**

| File | What it is |
|---|---|
| `_Assessment-Report_<tenant>.html` in the assessment folder | The full interactive report, as created by the run. |
| `full-report.html` in an evidence package | The same full report, packed for an auditor with a hash manifest. With `-Redact`, addresses and IDs are replaced. |
| `<Company>-Security-Report-<date>.html` | **Full report to share**, with your changes applied. |
| `<Company>-Working-Copy-<date>.html` | Your own saved copy, with notes. |
| `<Company>-Client-Summary-<date>.html` | The top priorities and next steps for a client. |
| `Executive-Summary-<date>.html` | The one-page summary without names. |

In **Details → Run details**, select the original `_Assessment-Provenance.json` and the original files you want to verify. Matching hashes check file contents against the manifest. They cannot establish who authored the manifest. Expect files saved from **Export** to have different bytes. See [Evidence packages](EVIDENCE-PACKAGE.md) before preparing a separate handoff.

## Appearance and generation options

**Appearance and preferences** offers Light, blue-tinted Dark, System and High contrast. Reports open in System, which follows the viewer's light or dark setting, until the viewer picks another or the report was generated with a specific `-ReportTheme`. **Compact** fits more cards and rows on screen. **Comfortable** increases spacing across all six views. Text size is independent of density. Older Neon and Console selections resolve to Dark. Blocked browser storage can limit preferences to the current session. White label controls branding only.

To regenerate a report, work from a copy of the assessment folder. The standalone generator also writes companion files into that folder even with a custom HTML path. Keep the original assessment, manifest, decision sidecar and working copies intact.

```powershell
./src/M365-Assess/Common/Export-AssessmentReport.ps1 `
    -AssessmentFolder './assessment-copy' `
    -ReportMode Lightweight `
    -OutputPath './assessment-copy/review.html'
```

Omit `-ReportMode` for Full. To roll back on a fresh copy, pass `-ReportMode Legacy` to either command. The previous renderer remains available for one stable release. Check the HTML, workbook and bridge against the original findings and scores. A regenerated file has a new hash.

**Compatibility.** Existing preview scripts using `-CandidateReport` alone continue to produce Lightweight reports. Using it with `-IncludeReportSources` selects Full. Replace those flags when adopting `-ReportMode`. Quick Scan still starts in **Findings** unless overridden with `-CompactReport:$false`.
