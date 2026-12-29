# Share a redacted report

A Full or Lightweight report names your tenant, accounts, groups and apps. When an insurer,
a prospect or another outside party needs to see the results, make a redacted copy:

```powershell
Export-M365RedactedReport -AssessmentFolder .\M365-Assessment\Assessment_20260330_143000_contoso
```

This writes `Redacted-Report_<date>.html` into the assessment folder. The original report
and the other files are only read, and an existing file is never replaced. To see how much
would be withheld without writing a file, add `-WhatIf`.

> **Read the copy before you share it.** It leaves out names, not weaknesses: it still says
> which checks failed. Share it only with people who may know that.

## What stays and what goes

The copy is not a report with names removed. It starts empty and receives only listed
fields, and only text that ships with the module word for word. Text that a check put
together from your tenant's data does not match, so it is withheld without anyone having
to recognize it as private.

| | Full report | Lightweight report | Redacted copy |
|---|---|---|---|
| Check results, severity, timing, scores | Yes | Yes | Yes |
| Framework controls and pass rates | Yes | Yes | Yes |
| Guidance and links to Microsoft Learn | Yes | Yes | Yes |
| MFA and Secure Score numbers | Yes | Yes | Yes |
| Which sections and collectors ran | Yes | Yes | Yes, without error messages |
| Check names | Yes | Yes | The general name if the original names something in your tenant |
| Observed and recommended values | Yes | Yes | Numbers and standard values such as `Disabled`. The rest shows **Withheld** |
| Organization, tenant ID, domains, logos | Yes | Yes | No |
| Accounts, roles, licenses, policies, apps, sites, devices | Yes | In findings and summaries | No |
| Evidence, source tables and attached files | Yes | Evidence only | No |
| Accepted risks, attestations, notes | Yes | Yes | No. The findings they cover count as open |
| Changed check results and trends | Yes | Yes | No |
| New, changed and removed accounts, roles, apps and devices | Yes | Yes | What changed and how often, without names |

The report says on every page, on screen and on paper, that data was left out, and how many
findings count as open because their accepted risk is not included. The Conditional Access,
SharePoint, Inventory and Secure Score pages are not in the copy. The Changes page is there only to count what was added,
changed or removed. The Value Opportunity page stays,
with the result of each feature and the names of the Microsoft products that include it. Seats,
renewal dates and active users are left out. Nothing can be recovered from
it through search, print, copy or export, because the withheld data is not in the file.

After writing the copy, the command reads it back and checks it separately: the page must
be the empty report page that ships with the module, every piece of text must be standard
text, and the number of results must match the original. If anything is off, it stops and
leaves no file.

## Before you share it

You are responsible for deciding that the copy is fit for its reader. Check at least:

- **Failed checks.** Together with your name they tell an attacker where to start. Send the
  copy over a channel you trust.
- **Compromise indicators.** If you ran the Compromise section, the copy shows which
  indicators were flagged.
- **Numbers.** MFA counts show roughly how many accounts you have. Counts in observed
  values, such as `12`, stay.
- **The assessment date and time**, and what you say in the message that comes with it.

A tenant value that happens to be the same as standard text, such as a group called
`Administrators`, is not recognized as yours.

## Limits

- Use the module version that created the report. Texts change between versions, and text
  that no longer matches is withheld.
- The report must be the original from the assessment folder. A working copy or shared copy
  saved from the report is refused, because findings you had hidden would show again.
- Legacy reports cannot be redacted.

For the redacted ZIP with findings, OSCAL files and hashes, see
[Evidence package](EVIDENCE-PACKAGE.md). It replaces addresses and IDs by pattern and can
leave display names in place. For a one-page summary without any names, use **Export →
Executive summary** in the report.
