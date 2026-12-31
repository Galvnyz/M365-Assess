# Security Policy

## Scope

An assessment with M365 Assess is **read-only**. `Invoke-M365Assessment` connects to Microsoft 365 services with `Get-*` cmdlets and Microsoft Graph read requests. It does not create, change or delete anything in the tenant.

The module also has setup commands, whose names start with `Grant-`. They do change the tenant, once, so that the assessment can read it. See [What setup changes](#what-setup-changes).

## Supported Versions

| Version | Supported |
|---------|-----------|
| Latest 3.x release | Yes |
| Older releases | No |

Security fixes go into a new release and not into older ones. To get them, run `Update-Module M365-Assess`.

## Reporting a Vulnerability

If you discover a security issue in this project, please report it responsibly:

1. **Do not** open a public GitHub issue for security vulnerabilities
2. Email the maintainer directly or use [GitHub Security Advisories](https://github.com/Galvnyz/M365-Assess/security/advisories/new)
3. Include steps to reproduce and any relevant logs (with tenant PII redacted)

You should receive a response within 72 hours. We will work with you to understand the issue and coordinate a fix before any public disclosure.

## Security Design Principles

- **Read-only assessment**: Collectors use only read cmdlets, Graph read requests and Graph permissions that read. A test in CI fails when a collector contains a command that writes.
- **One permission is broader than its name in our use**: Exchange Online PowerShell has no read-only app permission, so the app gets `Exchange.ManageAsApp`. What it can do there depends on its roles. With `-LeastPrivilege` those roles can only read.
- **No credential storage**: The tool never stores credentials, tokens, or secrets to disk. Authentication is delegated to Microsoft's identity libraries (MSAL).
- **Minimal permissions**: Each collector documents exactly which API permissions it requires. Certificate-based auth scopes are limited to the minimum needed.
- **PII in output**: Assessment output files contain tenant data (usernames, domains, policy names). Treat output folders as confidential and share only through secure channels. See [`docs/reference/DATA-HANDLING.md`](docs/reference/DATA-HANDLING.md) for what's collected per section, secure sharing patterns, retention recommendations, and GDPR/HIPAA/CMMC alignment notes.
- **Sample reports**: The included sample report in `docs/sample-report/` has all tenant PII replaced with fictional Contoso data.

## What setup changes

Setup is separate from the assessment. An administrator runs it once, each command shows what it will do and asks first, and `-WhatIf` shows the changes without making them.

| Command | What it changes in the tenant |
|---------|-------------------------------|
| `Grant-M365AssessConsent` | Creates or updates one app registration, grants it the permissions in [`PERMISSIONS.md`](docs/reference/PERMISSIONS.md), and assigns Security Reader, Global Reader and an Exchange role group that can only read. Without `-LeastPrivilege` it also adds the app to **Compliance Management**, an Exchange role group that can write |
| `Grant-M365AssessFabricAccess` | Turns on one Fabric tenant setting for one security group, so that the app can read the Power BI settings. `-Remove` undoes it |
| `Grant-M365AssessPowerPlatformAccess` | Registers the app as a Power Platform management application. That gives the app administrator rights there; the assessment only reads |

The administrator who runs setup signs in with Graph permissions that can write, such as `Application.ReadWrite.All`. The assessment app does not get those. To remove its access, delete the app registration.
