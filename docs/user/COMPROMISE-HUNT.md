# Compromise Indicators

The standard assessment answers "is this tenant configured securely?". The opt-in **Compromise** section answers a different question: "are there signs this tenant has already been compromised?". It looks for the artefacts an intruder typically leaves behind after taking over a mailbox or an account.

It is a point-in-time hunt, not monitoring. It does not replace Microsoft Defender, Microsoft Sentinel or any other SIEM, and it takes no action in the tenant.

## Running it

```powershell
# Compromise checks only
Invoke-M365Assessment -TenantId contoso.onmicrosoft.com -Section Compromise

# Alongside a normal assessment, reviewing 14 days of directory audit history
Invoke-M365Assessment -TenantId contoso.onmicrosoft.com `
    -Section Tenant,Identity,Email,Security,Compromise -CompromiseLookbackDays 14
```

The section is never included by `-Section All`. It reads the inbox rules of every mailbox, one mailbox at a time, so on a large tenant it can run for a long time. Name it explicitly when you want it.

### Permissions

The mailbox and directory checks use only access that other sections already request. The Identity Protection checks need three Graph read scopes that only this section asks for, and the audit log check needs the View-Only Audit Logs role. On an app registration, re-run `Grant-M365AssessConsent` once to add them; until then those checks report "not evaluated" and name the missing permission.

| Scope | Needs |
|---|---|
| Mailbox checks | Exchange Online, `View-Only Organization Management` |
| Directory checks | Microsoft Graph `AuditLog.Read.All`, `Directory.Read.All`, `Organization.Read.All` |
| Identity Protection checks | Microsoft Graph `IdentityRiskyUser.Read.All`, `IdentityRiskyServicePrincipal.Read.All`, `IdentityRiskEvent.Read.All`; Entra ID P2 for risky users and risk detections |
| Audit log check | Exchange Online, View-Only Audit Logs (in the `Compliance Management` role group) |

The four parts run independently. If Exchange Online cannot be reached, the Graph checks still run, and the other way round.

## What it checks

| Check | Looks for | Result when found | MITRE ATT&CK |
|---|---|---|---|
| `IOC-INBOXRULE-001` | Inbox rules that forward or redirect mail to an address outside your accepted domains, with how much mail Exchange delivered there in the last 90 days | Fail | T1114.003 |
| `IOC-INBOXRULE-002` | Inbox rules that delete or bury mail and also match finance or security keywords, use a punctuation-only name, or move mail to RSS or Conversation History folders | Warning | T1564.008 |
| `IOC-FORWARD-001` | Mailbox-level forwarding to an external address, with how much mail Exchange delivered there in the last 90 days | Warning | T1114.003 |
| `IOC-TRANSPORT-001` | Transport (mail flow) rules, enabled or disabled, that redirect, blind-copy, copy, add a recipient or send for approval to an address outside your accepted domains, with how much mail Exchange delivered there in the last 90 days | Warning | T1114.003 |
| `IOC-CONSENT-001` | Consent and permission grants in the window that include mail, file or directory-write permissions | Warning | T1528 |
| `IOC-SPCRED-001` | Secrets or certificates added to applications and service principals in the window | Warning | T1098.001 |
| `IOC-ROLEADD-001` | Members added to high-privilege directory roles in the window, directly or through Privileged Identity Management (PIM), and members made eligible for one. Each row names who asked for it | Warning | T1098.003 |
| `IOC-APPOWNER-001` | Owners added to applications or service principals in the window, leaving out the owner entry written when an account registers its own application | Warning | T1098.001 |
| `IOC-FEDERATION-001` | A domain switched to federated, or its federation settings (issuer, signing certificate, sign-in URLs) changed, in the window | Warning | T1484.002 |
| `IOC-CATAMPER-001` | Conditional Access policies deleted, turned off, switched to report-only or given new exclusions, and security defaults changes, in the window | Warning | T1556.009 |
| `IOC-MFAMETHOD-001` | Authentication methods or Temporary Access Passes created by an administrator, methods registered for a user by a different account, and methods a user registered within 24 hours after someone else reset their password | Warning | T1556.006 |
| `IOC-PARTNER-001` | Delegated admin partners added, and cross-tenant access or cross-tenant sync settings added or changed, in the window | Warning | T1199 |
| `IOC-RISKYUSER-001` | Users Entra ID Protection rates at medium or high risk, or confirmed compromised (needs Entra ID P2) | Fail if confirmed compromised, otherwise Warning | T1078.004 |
| `IOC-RISKYSP-001` | Service principals at risk or confirmed compromised | Fail if confirmed compromised, otherwise Warning | T1078.004 |
| `IOC-RISKEVENT-001` | High-risk detections, and token theft or adversary-in-the-middle detections at any level, in the window (needs Entra ID P2) | Warning | T1550.001 |
| `IOC-AUDITOFF-001` | Unified audit ingestion switched off, organisation mailbox auditing switched off, mailbox auditing switched off for a mailbox, or a mailbox audit bypass enabled, in the window | Fail | T1562.008 |

**Fail** means the artefact is strongly associated with compromise and should be checked first. It is still a potential sign, not proof. **Warning** means the event is often legitimate (a planned secret rotation, an approved admin) and needs a person to confirm it.

## Reading the results

Each check reports one of three outcomes:

| Outcome | Meaning |
|---|---|
| Indicators found (Fail or Warning) | Something matched. The report lists each event with the account, the target and what was found. |
| Pass | Nothing matched, **and** everything in scope was examined. The result states how much was examined, for example "examined 412 of 412 mailboxes". |
| Not collected or Unknown ("not evaluated") | Not collected means nothing could be read. Unknown means the check could not examine everything, for example a query was refused or some mailboxes could not be read. No conclusion can be drawn. The reason is given under "Limits of this check". |

A check never reports Pass on incomplete data. If the rules of 3 mailboxes out of 400 could not be read and nothing was found in the other 397, the result is Unknown, not Pass. If indicators were found and coverage was incomplete, the indicators are still reported, with a note that more may exist.

**A clean result is not proof that the tenant is uncompromised.** It covers only what these checks examine, over the window they could see.

Compromise results are not part of the posture score, the framework pass rates or the remediation roadmap. In the HTML report, flagged checks form a **Potential signs of compromise** group that ranks by severity with the other Briefing priorities, and **Review indicators** opens the full list. They also appear on a "Compromise Indicators" sheet in the XLSX, and in the `*-Compromise-*.csv` files in the assessment folder. The CSV files hold the full event lists; the report shows the first 50 events per check.

## Limits you should know about

- **Audit log retention.** Entra ID keeps directory audit logs for 7 days without a premium licence and 30 days with Entra ID P1 or P2. The directory checks state the window that was really visible. Asking for 30 days on a tenant that keeps 7 gives you 7.
- **Inbox rules have no creation date.** The hunt shows current rules and cannot say when a rule was added.
- **Archiving looks like exfiltration.** Third-party archiving and journaling services often use blind-copy transport rules. Confirm each `IOC-TRANSPORT-001` hit against your documented mail flow.
- **Hidden rules.** Rules hidden through direct MAPI manipulation are not returned by `Get-InboxRule`, even with `-IncludeHidden`.
- **Each outside address says what kind it is.** The event details say **Personal mail service** (such as Gmail or Outlook.com), **Domain also seen among** guests or connectors, or **Domain not seen among guests or connectors**. Personal mail is a common destination after an account takeover, but employees also forward mail to themselves.
- **Delivery counts cover the address, not the rule.** The message trace counts every message to the outside address, including mail that someone sent there by hand. When the trace could not be read, the result says so instead of showing zero. To see when a forward was set and by which account, run the Email section and open [Outside activity](RUN.md#outside-activity).
- **Legitimate activity matches too.** Real forwarding, real clean-up rules and routine secret rotations look the same as malicious ones. Every hit needs a human decision.
- **Fixed lists.** High-impact permissions and privileged roles are matched against fixed lists in the collector. Custom roles are not listed. Neither are activations through PIM, because the account was already eligible: look at who was made eligible.
- **Conditional Access detail.** Added exclusions are shown as object ids, not names. Changes to who a policy includes or which controls it grants are not flagged.
- **Federation noise.** Automatic AD FS token-signing certificate renewals change federation settings too, so they appear under `IOC-FEDERATION-001`.
- **Partner access.** Granular delegated admin (GDAP) relationships are approved in Partner Center and are not confirmed to appear in the directory audit log. Review standing partner access in the Microsoft 365 admin center under Settings > Partner relationships.
- **Identity Protection is Microsoft's signal.** The risk checks repeat what Entra ID Protection already shows, so the findings sit next to the other indicators. Low-risk users and detections, and risk that was dismissed, are left out. Without Workload Identities Premium, risky service principals can arrive with limited detail.
- **Audit logging off hides what follows.** Once unified audit ingestion is switched off, later events are not recorded, so the record of switching it off may be the last one. The current audit settings are checked by `EXO-AUDIT-001` and `EXO-AUDIT-002` in the Email section. One search returns at most 50,000 matching records; a busier window reports "not evaluated", so run it again with a shorter `-CompromiseLookbackDays`.
- **New app registrations.** Registering an application makes the creator its owner. Owner additions by the same account within five minutes of creating the application are left out of `IOC-APPOWNER-001`.
- **Not covered yet.** Sign-in anomalies outside Identity Protection are not examined.

## If the hunt finds something

1. Do not delete the artefact straight away. Record it first: the report and CSV are your evidence.
2. Confirm with the mailbox or application owner whether they made the change.
3. If it is unexpected, treat the account as compromised: reset the password, revoke sessions, review registered MFA methods and recent sign-ins, then remove the rule, grant, credential or role assignment.
4. Check what the attacker could reach through it (mail sent to the external address, data the application could read).
5. Follow your incident response process and any notification obligations.

When sharing results outside your organisation, use `-EvidencePackage -Redact` and review the package first. See [EVIDENCE-PACKAGE.md](EVIDENCE-PACKAGE.md) for what redaction does and does not remove.
