# Review SharePoint access before a Copilot rollout

Start with **SharePoint Online → Coverage**. Check the collection dates, missing sources and limits before deciding which sites to review. The tab keeps site evidence separate from the tenant configuration scores.

For example, a private project site has a broad Edit assignment and contains files labeled Confidential. Open **Sites**, select the site and trace the assignment to its source record. Ask the owner which group should edit that folder. A site-level label count and a permission count might refer to different files. Check the item and its other grants before changing anything.

## Choose what to collect

The ordinary Collaboration assessment checks tenant settings without requesting extra permissions for this review. Run the following examples in PowerShell 7.6 or later with an authorized [assessment identity](AUTHENTICATION.md). Replace the example tenant domain. You can choose sites from the inventory without knowing their URLs or IDs. Use Full or Lightweight report mode.

```powershell
$run = @{ TenantId = 'contoso.onmicrosoft.com'; Section = 'Collaboration' }

# Inventory sites and reported activity
Invoke-M365Assessment @run -SharePointReview

# Pick sites after inventory, then inspect permissions and verify owners and groups
Invoke-M365Assessment @run -SharePointSelectSites -SharePointResolveAccess -AutoBaseline

# Inspect every eligible site in priority order, with up to 25 sites per batch
Invoke-M365Assessment @run -SharePointInspectAll -SharePointResolveAccess -AutoBaseline

# Read only libraries, folders and files that have their own permissions
Invoke-M365Assessment @run -SharePointInspectAll -SharePointIncludeFiles -SharePointSkipInherited

# Inspect the first 50 sites in smaller batches
Invoke-M365Assessment @run -SharePointInspectSites 50 -SharePointBatchSize 10 -AutoBaseline

# Preview an all-site scan with local sharing reports as additional priority signals
Invoke-M365Assessment @run -SharePointInspectAll -SharePointReportPath './sharepoint-reports' -DryRun

# Include the inventory and read a local folder of exported evidence
Invoke-M365Assessment @run -SharePointReportPath './sharepoint-reports' -AutoBaseline

# Inspect a selected site without adding a tenant-wide site inventory
$site = 'https://contoso.sharepoint.com/sites/Finance'
Invoke-M365Assessment @run -SharePointSiteUrl $site -SharePointMaxItems 250

# Preview the extra reads and limits without connecting
Invoke-M365Assessment @run -SharePointSiteUrl $site -SharePointResolveAccess -DryRun

# Inspect one site and verify users and groups from the selected scope
Invoke-M365Assessment @run -SharePointSiteUrl $site -SharePointResolveAccess -AutoBaseline

# Include site settings and site administrators from an existing SPO admin session
Invoke-M365Assessment @run -SharePointSiteUrl $site -SharePointResolveAccess -SharePointReadSitePolicy -AutoBaseline

# Inspect several sites in one run
$sites = @($site, 'https://contoso.sharepoint.com/teams/Project Atlas')
Invoke-M365Assessment @run -SharePointSiteUrl $sites
```

- **Tenant verification** checks the connected Graph tenant before inventory or permission collection, including when using `-SkipConnection`. A domain name must match a verified domain on that organization. Supply its GUID if you cannot read the organization. With Collaboration selected, the review also requests `Policy.Read.All` to check Conditional Access targeting for SharePoint.
- **Inventory** uses [Microsoft Graph usage reports](https://learn.microsoft.com/en-us/graph/api/reportroot-getsharepointsiteusagedetail?view=graph-rest-1.0) with `Reports.Read.All`. Delegated users also need an appropriate reporting role. Usage can be delayed or concealed. An application identity with `Sites.Read.All` can also [enumerate sites across geographies](https://learn.microsoft.com/en-us/graph/api/site-getallsites?view=graph-rest-1.0). A last modification date alone cannot establish inactivity.
- **Hidden names** affect tenants where the report privacy setting is on, which is the [Microsoft 365 default](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/activity-reports?view=o365-worldwide). Usage records then carry no site ID, address or readable owner, so the review can't match them to sites. The SharePoint page shows a notice at the top when this happens. To include reported owners, last activity and file counts, a Global Administrator can clear **Conceal user, group, and site names in all reports** under **Settings → Org settings → Services → Reports** in the Microsoft 365 admin center. Check your privacy requirements first, wait a few minutes and run the assessment again. The setting can go back on afterward.
- **Local reports** are optional. The assessment connects to collect its inventory. The importer reads files locally and never starts a Microsoft report job, enables audit collection or runs downloaded scripts. If the same run cannot verify the tenant and sites, review the unmatched rows in Coverage.
- **Choose from inventory** with `-SharePointSelectSites` to pick up to 25 sites by number after collection. Type `/Finance` to filter the list by name or address, or `/` to clear the filter. Choose numbers from the displayed list. For unattended runs, use `-SharePointInspectAll` or `-SharePointInspectSites` with any positive site count. All three options include inventory automatically. Choose one of these options or supply URLs and IDs directly. The picker cannot run with `-NonInteractive`.
- **Delegated discovery** tries [Graph site search](https://learn.microsoft.com/en-us/graph/api/site-search?view=graph-rest-1.0) with `Sites.Read.All` if the usage report supplies no usable site IDs and URLs. This applies only to the picker and automatic inspection. The results are partial and depend on search indexing and the signed-in account's access. The assessment never attempts to match concealed names to search results. Inventory collection reads up to 1,000 pages for `-SharePointInspectAll` and 100 for other modes. Reaching a page limit leaves coverage partial.
- **Eligible sites** must have a verified, current inventory record. Discovery skips personal sites, deleted sites and conflicting records. A site with a missing or concealed address needs a composite Graph ID in the inventory to be eligible. Check **Coverage** if fewer sites are available than expected.
- **Known sites** can be selected by URL with `-SharePointSiteUrl`. Supply the full HTTPS address of a SharePoint site or subsite, including the tenant root. A trailing slash is optional. For a page such as `https://contoso.sharepoint.com/sites/Finance/SitePages/Home.aspx`, use `https://contoso.sharepoint.com/sites/Finance`. Omit credentials, query strings and fragments. Sharing links and file or folder URLs are unsupported. The assessment [resolves each site through Microsoft Graph](https://learn.microsoft.com/en-us/graph/api/site-get?view=graph-rest-1.0) and uses its stable ID for comparisons. If a lookup fails, check **Coverage** and confirm the current address and read access.
- **Existing scripts** can keep using `-SharePointSiteId` with a quoted composite Graph ID in the form `'hostname,site-collection-guid,web-guid'`. You can specify up to 25 URLs and IDs combined.
- **Selected libraries** use `Sites.Read.All`. Use `-SharePointLibraryId` to limit the review to specific drives (up to 50 IDs). Add `-SharePointIncludeFiles` to inspect file permissions alongside roots and folders. No file content is downloaded. The default limits are 500 items, 1,000 requests and 120 seconds per automatic batch or across one manual selection. Adjust `-SharePointMaxItems`, `-SharePointMaxRequests` and `-SharePointMaxSeconds` or select fewer libraries if collection stops early. [Graph limits permission visibility](https://learn.microsoft.com/en-us/graph/api/driveitem-list-permissions?view=graph-rest-1.0) for callers who do not own an item. A targeted read cannot establish that all access paths have been found.

## Skip items that inherit

Most folders and files have no permissions of their own. The review still reads each one unless you add `-SharePointSkipInherited` or run with `-Comprehensive`, which turns it on. `-SharePointSkipInherited` lists each library once and reads permissions only for the library itself and for items that Microsoft Graph [marks as having their own](https://learn.microsoft.com/en-us/graph/api/driveitem-delta?view=graph-rest-1.0#scanning-permissions-hierarchies). The other items are counted as skipped in **Coverage** with the reason **InheritedItemsNotRead**. Their access follows the nearest folder or library that is listed.

The listing doesn't count toward `-SharePointMaxItems`. The request and time limits still apply. If Graph doesn't mark the items in a library, the review reads every item as usual. A run with this option compares only with earlier runs that used it too, so the first comprehensive run after this change has no SharePoint permissions to compare with. To read every item in a comprehensive run, add `-SharePointSkipInherited:$false`.

## Scan every eligible site

`-SharePointInspectAll` works through the current inventory, one site at a time. Use `-SharePointBatchSize` to set a maximum of 1 to 25 sites per batch. Large tenants can take hours. A smaller batch gives each site a larger share of the read budget and can increase total requests.

The scan order uses the strongest available signal from the past 30 days. It does not change the tenant score. For example, a reported Anyone link on a project site puts that site ahead of a public team site without direct sharing evidence.

1. Recent, matched reports of Anyone links, Everyone or Everyone except external users permissions, organization links and external access go first.
2. Sharing activity and recent broad grants from the previous automatic baseline come next. `-AutoBaseline` uses the latest automatic baseline for the same tenant GUID in the output folder. Historical observations guide the order only. The assessment reads the site again.
3. Permissive site settings and public privacy are weaker indicators. The scan includes **Unranked** sites last. Site collection ID breaks ties. Where no signals are available, the order is deterministic and no risk conclusion is possible.

The [Graph usage report](https://learn.microsoft.com/en-us/graph/api/reportroot-getsharepointsiteusagedetail?view=graph-rest-1.0) may omit the [sharing activity fields](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/sharepoint-site-usage-ww) shown in the admin center. Supply current permissions or sharing reports with `-SharePointReportPath` for stronger signals on a first run. File counts, site names and missing owners alone do not establish broad sharing.

If a batch runs out of items, requests or time, the next untouched site starts a fresh batch. Site settings and the owner and group checks of a batch start with their own request and time limit, so a large library doesn't leave them without any. A site that hits a limit remains capped. Retry that site separately with a larger budget or a specific library. A denied site is recorded and the scan continues. Cancellation, a tenant change or a throttle that cannot be retried safely stops the queue. The remaining sites are marked **NotStarted**.

Check **SharePoint Online → Coverage** and the private `_SharePoint-Scan.csv` for the order, priority reason, batch and permission-read outcome of each selected site. Directory and site policy gaps appear separately in Coverage. A completed scan can still miss sites outside the inventory and permissions hidden from the caller.

The report and baseline use the primary `31b-SharePoint-Review.csv` with up to 25,000 detail rows and its coverage notices within 32 MiB. When automatic scans exceed that size, additional normalized evidence goes into numbered private CSVs starting at `_SharePoint-Review-000002.csv`. The report and comparison are marked partial. Sites with permission records in those files are listed as **with data outside the report**, and each one names the file to open. Keep these files with the assessment and restrict access to them.

## Choose an evidence source

The interactive wizard offers **SharePoint review** when Collaboration or Inventory is selected. At the site prompt, enter **A** for all eligible sites, **P** to choose from inventory after collection, a positive number for the highest-priority sites, or paste site URLs or composite Graph IDs separated by spaces. Press Enter to skip targeted permission reads. Use `-DryRun` to preview the scope and permissions. The preview does not look up the sites. The review needs no Copilot seats. These are additional source requirements. The sections selected for the rest of the assessment keep their existing [permissions](../reference/PERMISSIONS.md).

| Source | Identity and prerequisites | Availability and timing | What remains unknown |
| --- | --- | --- | --- |
| [Site usage](https://learn.microsoft.com/en-us/graph/api/reportroot-getsharepointsiteusagedetail?view=graph-rest-1.0) | Graph application or delegated `Reports.Read.All`. Delegated access also needs a reporting role such as Reports Reader. | PowerShell 7, Global service only. Read the report refresh date and window in the CSV. | Concealed or delayed rows, missing sites and current ownership. In US Government L4, L5 and China, use application inventory, delegated discovery or direct selection. |
| [Site inventory](https://learn.microsoft.com/en-us/graph/api/site-getallsites?view=graph-rest-1.0) | Graph application `Sites.Read.All`. | PowerShell 7, Global, US Government L4 and L5, and China. Metadata at collection time. | Partial pages and excluded personal sites. Activity still needs usage evidence. |
| [Library permissions](https://learn.microsoft.com/en-us/graph/api/driveitem-list-permissions?view=graph-rest-1.0) | Selected Graph sites with `Sites.Read.All`, delegated or application. | PowerShell 7, direct reads against the connected Graph cloud. | Results depend on the caller. Missing inheritance metadata cannot identify a direct grant. File permission reads require `-SharePointIncludeFiles`. |
| [Direct membership](https://learn.microsoft.com/en-us/graph/api/group-list-members?view=graph-rest-1.0) and [group owners](https://learn.microsoft.com/en-us/graph/api/group-list-owners?view=graph-rest-1.0) | Optional `-SharePointResolveAccess`, Graph `GroupMember.Read.All` or existing `Group.Read.All`, and `User.Read.All` for user state. [Group site](https://learn.microsoft.com/en-us/graph/api/site-get?view=graph-rest-1.0) verification uses `Sites.Read.All`. | Delegated or application in the four Graph clouds above. Observed at lookup time. | Limited directory objects, hidden groups, propagation delays and service principals. Synced, distribution and Exchange-created group ownership can be unavailable. |
| [Site properties](https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-sposite?view=sharepoint-ps), [site groups](https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-spositegroup?view=sharepoint-ps) and [site users](https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-spouser?view=sharepoint-ps) | Optional `-SharePointReadSitePolicy`. Use a pre-connected Windows SharePoint Online Management Shell session for the same tenant, with SharePoint administrator rights. Site user reads also need existing site collection admin rights. | Use only where the cmdlets are available to the assessment process in that cloud. Reads each selected identity separately. | Unsupported platforms, unavailable properties, inaccessible groups and unverified site addresses remain gaps. Bulk defaults are unreliable. Supply verified CSVs if the session is unavailable. |
| Local CSVs and ZIPs | An authorized administrator or site owner prepares the files below. The importer itself needs no new service access. | Cross-platform with matching English schemas and tenant-bound inventory. Source license, cloud availability and delay vary by report. | No export can prove what a Copilot prompt returned. Import time never updates the observation date. |

### Verify owners and nested groups

A usage contact, primary administrator and business contact have different responsibilities. Check **Ownership** for separate lists and account states. Group-connected sites use the Microsoft 365 group owner list after verifying the group's root site. A [private or shared channel](https://learn.microsoft.com/en-us/sharepoint/modern-experience-sharing-permissions) needs its own Teams owner roster. Supply that roster locally. The reviewer never treats parent Team owners as channel owners. Other sites use site collection administrators. A complete, dated list with known states is required to distinguish no active owner, one enabled owner and several enabled owners. An enabled account still needs to confirm business responsibility.

SharePoint gives the owners of a connected Microsoft 365 group more access than its members. The review keeps the two apart: a grant to the owners is expanded to the group's owner list and labelled with the group name and **owners**.

`-SharePointResolveAccess` without a site selection uses up to 25 verified inventory sites, prioritizing sites with matching group or policy evidence. Use `-SharePointSelectSites` or `-SharePointSiteUrl` to choose specific sites. The resolver follows assigned groups through up to six levels, 250 groups and 5,000 direct membership records per automatic batch or manual selection. It reads up to 200 directory owners per group. A site user or SharePoint group listing reaching 201 entries needs a separate roster. Site URL lookups, targeted library reads, site settings and directory checks share the serial request and elapsed-time limits of a manual selection. During a capped run, select fewer sites or libraries and repeat. The assessment does not save reusable tokens.

Open **By audience → Pilot scope** to paste up to 100 site collection or directory object GUIDs. Matching happens locally against observed records. Open **Trace this path** to check each contributing grant and membership. The offline viewer stops repeated branches, limits depth to eight, displays up to 5,000 paths per site and limits traversal to 100,000 steps per review. A warning identifies incomplete reach. Separate direct shares remain visible after a group change. Membership and an assigned permission alone cannot prove effective access.

After a one-time review, disconnect any optional SharePoint session you opened with `Disconnect-SPOService`. Have the tenant administrator remove any temporary consent or role assignment they approved for this assessment, after checking whether other workloads use it. No role is assigned by this tool.

## Prepare Microsoft reports

In the SharePoint admin center, open **Reports → Data access governance**. Download any available subset into a private local folder. Keep original exports for verification. Availability and limits depend on [licensing and collection history](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-reports). E5 access without SharePoint Advanced Management can provide activity reports limited to 10,000 sites. Check available reports before requesting additional rights.

| Source | What to look for | Limits |
| --- | --- | --- |
| [Organization site permissions](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-site-permissions-report) | Number of users having access, Anyone links, permissions for Everyone or Everyone except external users (EEEU) | Excludes archived and NoAccess sites. Can lag 48 hours. The first run can take five days and reruns are 30 days apart. |
| [Sharing links activity](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-sharing-links-report) or [EEEU activity](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-everyone-except-external-user-report) | Newly created links or items shared with EEEU in the reported period | Up to 28 days, potentially shorter. Ranked sites and filters limit coverage. Activity cannot show whether access still works. |
| [File sensitivity](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-sensitivity-label-report) | File count for a selected label | Up to 10,000 sites. Can lag 120 hours. Keep file labels separate from site classification. |
| [Everyone or EEEU detail](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-detailed-eeeu-everyone-permissions-report) | CSV or ZIP with recipient, scope, item type, role and any parent group | Requires a prior organization snapshot and the SharePoint Advanced Management Administrator role. Covers both workloads, omits system grants and stops at one million rows. OneDrive rows are excluded here. |
| [Selected users or groups](https://learn.microsoft.com/en-us/sharepoint/data-access-governance-site-permissions-users-report) | Microsoft Entra object ID, site access and direct item count | Only covers requested principals. User reports include indirect counts. Group reports omit them. Counts can overlap. |
| [Site sharing](https://learn.microsoft.com/en-us/sharepoint/sharing-reports) | A site admin can use **Site usage → Shared with external users → Run report** independently of the organization snapshot. Save to a restricted folder and name the downloaded copy `<site-collection-guid>.csv`. | Resource Path must match the inventoried site. Omits Anyone links, some unclicked links and individual members of groups. |

If you generate reports with [SharePoint Online PowerShell](https://learn.microsoft.com/en-us/sharepoint/powershell-for-data-access-governance), Microsoft specifies `Microsoft.Online.SharePoint.PowerShell` 16.0.25409 or later for general data access governance and 16.0.27215.12000 or later for Everyone and EEEU detail. Importing saved files requires neither that module nor the role used to create them.

### File requirements and troubleshooting

Use English column headings. Keep a full, unambiguous **Site ID** or **Site URL** matching the current inventory. If present, the tenant ID must match. The importer accepts comma, semicolon or tab separators, UTF-8 or BOM-marked UTF-16, and ZIP archives with top-level CSV entries only. The local limits are 128 entries, 32 MiB per CSV, 128 MiB total and 25,000 review records. Each normalized review or changes CSV must also fit within 32 MiB and match the summary count. Coverage identifies excluded tables. Split large exports by site before importing. Preserve source dates and filters when doing so.

If an export has different headings, work on a copy. Use **Number of links created**, **Items shared with EEEU** or **Files with sensitivity label** for the relevant measure. Include **Link Type** or **Label Name** when known. Use **Report Date** for generation time and **ObservedAtUtc** only when an observation date is known. Supply **WindowDays**, **Filters**, **Capped** and **RowLimit** if documented by the source. Use ISO dates or timestamps with a time zone. Leave missing counts blank. Never substitute zero or the import date. Reports older than 30 days carry a stale-data note. Rechecks evaluate the age of each export at its own collection time, so a monthly snapshot can be compared with the prior month. Older baselines without a recorded collection time use the current date as a conservative fallback.

To add verified site policy settings, create a separate CSV using the following example. Use the actual tenant and site collection GUIDs. Record only values confirmed at the stated time. Leave unavailable fields blank.

```csv
TenantId,SiteId,ObservedAtUtc,SharingCapability,DefaultLinkType,RestrictedContentDiscovery,RestrictedAccessControl
33333333-3333-3333-3333-333333333333,11111111-1111-1111-1111-111111111111,2026-08-01T09:00:00Z,ExternalUserSharingOnly,Direct,True,False
```

Use [SharePoint setting names](https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/set-sposite?view=sharepoint-ps). The more restrictive [organization or site limit](https://learn.microsoft.com/en-us/sharepoint/external-sharing-overview) applies. Check any [suspended links](https://learn.microsoft.com/en-us/sharepoint/change-external-sharing-site) before relaxing an organization restriction.

### Add owner and membership evidence from an administrator

Place a separate CSV beside the Microsoft exports. The following fictional contact and roster share a site, role, source file and observation time. Replace all IDs and timestamps with verified values. Add each known owner as a separate row. The expected count is the number of distinct accounts, including disabled accounts.

```csv
TenantId,SiteId,ObservedAtUtc,AccessRecord,OwnerRole,RosterStatus,ExpectedCount,PrincipalType,PrincipalId,PrincipalLabel,AccountState
33333333-3333-3333-3333-333333333333,11111111-1111-1111-1111-111111111111,2026-08-01T09:00:00Z,OwnerRoster,ChannelOwner,Complete,1,,,,
33333333-3333-3333-3333-333333333333,11111111-1111-1111-1111-111111111111,2026-08-01T09:00:00Z,Owner,ChannelOwner,,,User,44444444-4444-4444-4444-444444444444,Pilot lead,Enabled
```

All access records require `TenantId`, `SiteId`, `ObservedAtUtc` and `AccessRecord`. Use directory GUIDs for users and directory groups. A numeric SharePoint group ID is local to its site collection. Never match names across sites. Use the exact spelling shown for record types.

| AccessRecord | Additional columns |
| --- | --- |
| `OwnerRoster` and `Owner` | `OwnerRole` is `GroupOwner`, `ChannelOwner`, `SiteAdmin`, `PrimaryAdmin` or `BusinessContact`. |
| `GroupRoster` and `Member` | `GroupId` and `GroupKind` identify the direct parent. Use `Group`, `SharePointGroup`, `Microsoft365Group`, `DynamicGroup` or `HiddenGroup`. `GroupLabel` is optional. Record each immediate membership separately so that the chain can be checked. |
| Both roster types | `RosterStatus` is `Complete`, `Partial`, `Denied` or `Hidden`. `ExpectedCount` is required. Only declare complete after checking every page and counting distinct IDs. An incomplete list with zero observed entries cannot establish absence. |
| `Owner`, `Member`, `Assignment` and `Eligibility` | `PrincipalId` and `PrincipalType` identify a `User`, `Guest` or `ExternalParticipant`. A member or assignment may also reference a `Group` or `SharePointGroup`. Add an optional safe `PrincipalLabel`. Supply `AccountState` as `Enabled`, `Disabled`, `Deleted` or `Unknown`. |
| `Assignment` | Use stable GUIDs for `GrantId` and `ScopeId`, plus `ScopeType` (Site, Web, Library, Folder, File or Item), `Role` and `Inheritance` (Direct, Inherited or Unknown). Inherited grants require `ParentScopeId`. Use `WebId`, `LibraryId` and `ItemId` when known. |
| `Eligibility` | Use `Eligibility` of `Eligible`, `Ineligible` or `Unknown` from an independent [Restricted Access Control](https://learn.microsoft.com/en-us/sharepoint/restricted-access-control) check. This records the group restriction separately from the grant. |

In the separate policy CSV, include `SiteKind` (Group, Communication, Classic, Channel, PrivateChannel or SharedChannel). A Group site can have a verified `GroupId`. Additional fields include `DefaultLinkPermission`, `DomainRestriction`, `MembersCanShare`, `GuestExpiryDays`, `OverrideGuestExpiry`, `LinkExpiryDays`, `OverrideLinkExpiry`, `LockState` and `ArchiveStatus`. Preserve the difference between an override and the tenant default. Leave unknown properties blank.

Report [Restricted SharePoint Search](https://learn.microsoft.com/en-us/sharepoint/restricted-sharepoint-search) as `RestrictedSharePointSearch` (InScope, OutOfScope, Disabled or Unknown). Separately check [discovery restrictions](https://learn.microsoft.com/en-us/sharepoint/restricted-content-discovery), the applicable Purview policy, exclusions and enforcement. Use `DlpScope` (Included, Excluded or Unknown) and `DlpMode` (Enforced, Simulation, Disabled or Unknown). A simulated rule or a site label cannot establish that a particular file is blocked.

## How priorities work

**Now** highlights current evidence of broad internal write permissions. **Next** asks an owner to verify the intended audience, link use, external access or site lifecycle. Label and sharing counts on the same site prompt a check for overlap. Only item-level evidence can establish that they coincide. **Verify** flags missing, dated or conflicting evidence. **Review** means none of those priorities applied to available records.

The report uses the newest comparable observations for each assignment. It retains simultaneous roles and keeps original source rows available. Undated, future, conflicting, capped or more than 30-day-old observations need verification. A report generation date can help compare exports but cannot tell you when someone used a permission. The inactivity threshold in Coverage starts at 180 days and uses the usage report's refresh date.

## Verify and hand off

1. Open **By audience** or **Sites**. Select a task and follow its record to **Details → Source tables**. In `31b-SharePoint-Review.csv`, **Source** identifies the file by sorted position and ZIP entry number. **SourceRow** counts data rows from one, excluding the header. Keep the original folder and ordering intact. Check **Reason** and **NextStep** for duplicate, excluded, rejected or unmatched records.
2. Verify the actual item and audience in SharePoint with the owner. [Anyone and organization links](https://learn.microsoft.com/en-us/sharepoint/shareable-links-anyone-specific-people-organization) alone do not make an item searchable for everyone or prove that Copilot returned it. Microsoft 365 can redeem organization links automatically for recipients. Removing a link leaves independent direct and group grants in place.
3. Open **Owner and ticket**. Choose the assignment when several paths support the recommendation. Set the owner, timing, task status, ticket and notes. Reopen a saved assignment through **Actions → Saved SharePoint tasks**. Closing a task does not change the evidence. A dated, identifiable grant can also record intended use, approver, rationale and a future review date. For example, a handbook owner might approve staff Read access until the next content review. That approval applies only to that assignment. A different audience, scope or role requires another review. Expiry uses the UTC date. The evidence, ranking and tenant score stay unchanged.
4. Check **Preview ticket** before copying or exporting the task. The report submits no tickets and changes no permissions. Save a **working copy** to keep site tasks and approvals. **Full report to share** omits these private edits while retaining the report's underlying evidence. Repeat the same command with `-AutoBaseline`, the same account and the same output folder after collecting fresh evidence. Open **SharePoint Online → Changes** on the second run. A comparable, newer Everyone or EEEU detail report can verify a removed broad assignment. A newer complete chain of rosters with the same group grant can verify a removed membership path. Check **Changes** for other routes, dropped sources and sites that no longer have a comparable observation. If a review was cut short for some sites, **Changes** still compares paths that both reviews recorded in fully read libraries. A path seen in only one of them stays a comparison gap, because the missing part could hold it. Policy and owner changes have a separate count. Site counts can overlap when different assignments change. Verify any remaining direct grants, group membership and links before closing the ticket.
5. Protect the report and its companion files. Full embeds approved source tables, including normalized private evidence. Lightweight verifies separately selected originals and still contains assessment data. Neither is anonymous. Share only the reviewed task with its intended recipient. See [report delivery](REPORT-MIGRATION.md) for copy and export behavior.

## Try the fictional pilot

Generate fresh observations with the [sample script](../../tests/JavaScript/spo-fixture.ps1) in a source checkout. The script uses the installed project dependencies and local report bundle. It does not sign in to any service. Choose a new folder each time.

```powershell
pwsh -NoProfile -File ./tests/JavaScript/spo-fixture.ps1 -Folder ./spo-example
```

Open `Initial/SharePoint-Full.html`, select **SharePoint** and investigate HR operations. Next open `Recheck/SharePoint-Full.html` and select **SharePoint → Changes**. The input folders stay separate from the generated assessment folders. For Lightweight, supply the original `31-SharePoint-Inventory.csv`, `31b-SharePoint-Review.csv` and, for the second run, `31c-SharePoint-Changes.csv` from that run's folder.

| Fictional site | First observation | Expected recheck |
| --- | --- | --- |
| HR operations | A private site grants Edit to Everyone except external users on a folder. Restricted discovery is enabled. Two enabled group owners are listed. | **Narrowed** to Read. Ask whether all staff still need Read. |
| Employee handbook | Published Read access for staff has a dated approval in Full. Open **Owner and ticket** to see the purpose and due date. | Read persists. Approval covers this assignment only. A new Edit permission would require a new decision. |
| Project Atlas | A former partner has an assigned path through Partner team and Atlas visitors, plus a direct file share. The only group owner is disabled. The reported access restriction blocks this account and DLP is in simulation. | The membership path was removed. The direct grant remains. Verify eligibility separately and involve the SharePoint administrator. |
| Legal workspace | A private channel has one enabled channel owner, five labeled files and three Anyone links. | No item-level overlap is established. Ask for the matching item IDs and review the backup owner. |
| Research archive | The ownership lookup was denied, inventory is incomplete and an activity report is stale. A separate file permission was seen. | The latest export omits the assignment. Coverage changed. Repeat the same selection before drawing conclusions. |

To focus on the former partner in either run, enter `eeeeeeee-1111-2222-3333-444444444441` in **By audience → Pilot scope**. The only matching site is Project Atlas. Open the membership trace and compare the individual file assignment in both reports.
