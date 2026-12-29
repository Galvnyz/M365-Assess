<#
.SYNOPSIS
    Runs a comprehensive read-only Microsoft 365 environment assessment.
.DESCRIPTION
    Orchestrates all M365 assessment collector scripts to produce a folder of CSV
    reports covering identity, email, security, devices, collaboration, and hybrid
    sync. Each section runs independently — failures in one section do not block
    others. All operations are strictly read-only (Get-* cmdlets only).

    Designed for IT consultants assessing SMB clients (10-500 users) with
    Microsoft-based cloud environments.
.NOTES
    Author:  Daren9m
.PARAMETER Section
    One or more assessment sections to run. Valid values: Tenant, Identity,
    Licensing, Email, Intune, Security, Collaboration, Hybrid, PowerBI,
    PowerPlatform, Inventory, ActiveDirectory, SOC2, ValueOpportunity, Compromise, All.
    Defaults to all standard sections. Use 'All' to include opt-in sections
    (Inventory, ActiveDirectory, SOC2, ValueOpportunity) in a single value.
    'Compromise' hunts for indicators of compromise (suspicious inbox rules,
    external forwarding, risky consent grants, new app credentials, privileged
    role additions). It reads every mailbox, so it is never implied by 'All'
    and must be named explicitly, for example -Section All,Compromise.
.PARAMETER CompromiseLookbackDays
    How many days of directory audit history the Compromise section reviews
    (1-90, default 30). Entra ID keeps these logs for 7 days without a premium
    licence and 30 days with Entra ID P1 or P2; each finding states the window
    that was really visible.
.PARAMETER TenantId
    Tenant ID or domain (e.g., 'contoso.onmicrosoft.com').
.PARAMETER OutputFolder
    Root folder for assessment output. A timestamped subfolder is created
    automatically. Defaults to '.\M365-Assessment'.
.PARAMETER SkipConnection
    Use pre-existing service connections instead of connecting automatically.
.PARAMETER ClientId
    Application (client) ID for app-only authentication.
.PARAMETER CertificateThumbprint
    Certificate thumbprint for app-only authentication. For Exchange Online and Purview
    this is Windows-only; on Linux/macOS use -Certificate or -CertificatePath.
.PARAMETER Certificate
    App-only authentication certificate as an X509Certificate2 object. Portable across
    Windows, Linux and macOS -- recommended for non-Windows runs.
.PARAMETER CertificatePath
    Path to a certificate file (.pfx/.p12) for app-only authentication, loaded with
    -CertificatePassword. Portable alternative to -CertificateThumbprint.
.PARAMETER CertificatePassword
    SecureString password protecting the -CertificatePath file, if any.
.PARAMETER ClientSecret
    Client secret for app-only authentication. Less secure than certificate
    auth -- prefer -CertificateThumbprint for production use.
.PARAMETER UserPrincipalName
    User principal name (e.g., 'admin@contoso.onmicrosoft.com') for interactive
    authentication to Exchange Online and Purview. Specifying this can bypass
    Windows Authentication Manager (WAM) broker errors on some systems.
.PARAMETER ManagedIdentity
    Use Azure managed identity authentication. Requires the script to be running
    on an Azure resource with a system-assigned or user-assigned managed identity
    (e.g., Azure VM, Azure Functions, Azure Automation). Purview and Power BI do
    not support managed identity and will fall back with a warning.
.PARAMETER DisableWAM
    Kept for compatibility. Interactive Exchange/Purview sign-in now always skips the
    WAM broker, because Graph's broker runtime (loaded first) breaks Exchange's in the
    same process. Graph retains its own authentication settings.
.PARAMETER UseDeviceCode
    Use device code authentication flow instead of browser-based interactive auth.
    Displays a code and URL that you can open in any browser profile, which is
    useful on machines with multiple Edge profiles (e.g., corporate + GCC).
    Note: Purview (Security & Compliance) does not support device code and will
    fall back to browser-based or UPN-hint authentication.
.PARAMETER M365Environment
    Target cloud environment for all service connections. Commercial and GCC
    use standard endpoints. GCCHigh and DoD use sovereign cloud endpoints.
    Auto-detected from tenant metadata when not explicitly specified.
.PARAMETER SkipPurview
    Skips all Purview-connected collectors (DLP Policies, Compliance Security
    Config, Purview Retention Config) and their Security and Compliance
    connection. Saves ~46 seconds of latency when Purview data is not needed.
.PARAMETER OpenReport
    Automatically open the generated HTML report in the default browser after
    generation. Works on Windows, macOS, and Linux.
.PARAMETER ReportTheme
    Theme the HTML report opens with until the viewer picks one. Valid values: System
    (default, follows the viewer's light or dark setting), Neon, Console, Light,
    HighContrast. With -ReportMode Legacy, System opens as Neon.
.PARAMETER WhiteLabel
    Strips all M365-Assess and GitHub identity from the report (hides the GitHub
    link and open-source attribution in the React app). The header shows the
    tenant's company name and its Entra company branding logo, when one is set.
.PARAMETER LogoPath
    SVG, PNG or JPEG logo (up to 1 MB) to show in the header of a white label report,
    in place of the company name and the tenant's own logo. The file is embedded in
    the report. Requires -WhiteLabel.
.PARAMETER BrandColor
    One to four hex colors for a white label report, such as '#0078D4','#FFB900'. The
    first fills the header, colors links and buttons, and tints the backgrounds. The
    others form a band under the header, and the second colors the Export button. Colors that mean Fail, Warning, Pass or Review stay
    the same. Requires -WhiteLabel.
.PARAMETER SharePointReview
    Include SharePoint site inventory with Collaboration. This is a metadata baseline.
    Add SharePointInspectAll, SharePointInspectSites or SharePointSelectSites for permission reads.
.PARAMETER SharePointResolveAccess
    Opt into owner account and directory group verification for selected sites or a
    bounded inventory batch. Requires User.Read.All and GroupMember.Read.All or Group.Read.All.
.PARAMETER SharePointReadSitePolicy
    Read per-site settings on Graph-verified selected sites through a preconnected
    SharePoint Online Management Shell. Combine with SharePointResolveAccess for administration rosters.
.PARAMETER SharePointReportPath
    Local folder of SharePoint permissions, activity or policy CSVs and detailed ZIP reports.
    Only matched, minimized evidence is included. Requires Collaboration or Inventory.
.PARAMETER SharePointInspectSites
    Inspect up to this many eligible sites in priority order. Implies SharePointReview.
.PARAMETER SharePointInspectAll
    Discover and inspect all eligible sites in sequential batches. Sites with evidence
    of broader sharing go first. Unranked sites are included. Implies SharePointReview.
.PARAMETER SharePointBatchSize
    Maximum sites per automatic batch (1 to 25, default 25). Each batch has its own
    item, request, directory and time budgets. Large inventories can take many hours.
.PARAMETER SharePointSelectSites
    Discover sites and choose up to 25 by number in the console. Implies SharePointReview.
    Use SharePointInspectSites instead for unattended runs.
.PARAMETER SharePointSiteUrl
    One or more HTTPS SharePoint site URLs for targeted library and folder inspection.
    You can combine URLs and Graph IDs for up to 25 sites total.
.PARAMETER SharePointSiteId
    One to 25 Graph composite site IDs for targeted, read-only library and folder inspection.
.PARAMETER SharePointLibraryId
    Optional allowlist of up to 50 drive IDs in the selected sites.
.PARAMETER SharePointIncludeFiles
    Include file permission metadata in targeted reads. Never downloads content.
.PARAMETER SharePointSkipInherited
    Read permissions only for libraries and for folders and files that have their own.
    Items that inherit are listed and counted, not read one by one. Much faster in
    large libraries. On with -Comprehensive, otherwise off by default. Use
    -SharePointSkipInherited:$false to read every item. Results compare only with
    runs that use the same setting.
.PARAMETER SharePointMaxItems
    Limit targeted reads to 500 items by default, per batch for automatic scans.
.PARAMETER SharePointMaxRequests
    Limit targeted reads to 1000 requests by default, per batch for automatic scans.
    In an automatic scan, the site settings and the owner checks of a batch each get their own.
.PARAMETER SharePointMaxSeconds
    Allow 120 seconds for targeted reads by default, per batch for automatic scans.
    In an automatic scan, the site settings and the owner checks of a batch each get their own.
.PARAMETER ReportMode
    Full (default) embeds approved source records and available workbook and JSON
    exports in the offline HTML. Lightweight keeps those files separate. Both
    contain sensitive findings. Legacy uses the previous renderer for rollback.
.PARAMETER CandidateReport
    Compatibility switch for preview scripts. Used alone it selects Lightweight.
.PARAMETER IncludeReportSources
    Compatibility switch paired with -CandidateReport to select Full.
.PARAMETER CompactReport
    Open the report in Findings. This does not change source inclusion. With
    -ReportMode Legacy, produce a findings-focused report without the overview,
    posture, scoring, trend, framework, domain and appendix sections. Set by
    -QuickScan unless overridden with -CompactReport:$false.
.PARAMETER QuickScan
    Run only Critical and High severity checks. Useful for CI/CD pipelines
    and daily monitoring. Collectors with no qualifying checks are skipped
    entirely. The report shows a "Quick Scan Mode" banner and automatically
    sets -CompactReport. Override with -CompactReport:$false to keep the
    full report structure. The outside activity report is left out, because it
    reads months of history.

    Also checks folder permissions on the 10 SharePoint sites with the strongest
    signs of oversharing, for at most about 20 seconds a site. Any SharePoint
    option you pass replaces this check, and -SharePointReview:$false turns it
    off. Runs with -FailOn leave it out.
.PARAMETER Comprehensive
    Collect everything and produce every output in one run. Turns on all sections
    including Compromise, the SharePoint review of every eligible site (folders,
    files, owners and nested groups), -AutoBaseline, -IncludeTrend,
    -EvidencePackage and every -OscalFramework. Data that can't be reached is
    reported as a gap and the run continues.

    Any option you pass yourself wins, so you can narrow the run, for example
    -Comprehensive -SharePointInspectSites 50 or -SharePointIncludeFiles:$false.
    Large tenants can take hours because every mailbox and site is read.
    Cannot be combined with -QuickScan.
.PARAMETER SaveBaseline
    Save the current assessment as a baseline snapshot under the output folder's
    Baselines subfolder. Use with -CompareBaseline on a later run to detect
    policy drift.

    Switch form:
      -SaveBaseline                                  Auto-labels as 'manual-yyyyMMdd-HHmmss'.
      -SaveBaseline -BaselineLabel '<label>'         Saves under the supplied label (e.g. 'sprint-end').

    For unattended/scheduled runs that auto-compare to the previous run, prefer
    -AutoBaseline (saves under 'auto-<timestamp>' and reads the most-recent auto
    baseline back automatically).
.PARAMETER BaselineLabel
    Optional custom label for the baseline snapshot. Only takes effect when
    -SaveBaseline is also supplied. Without -SaveBaseline this parameter is ignored.
    The label is sanitized by Export-AssessmentBaseline; non-word characters
    become underscores.
.PARAMETER CompareBaseline
    Label of a previously saved baseline to compare against. Generates a drift
    report highlighting settings that changed since the baseline was captured.
    Version-aware: when the registry version differs from the baseline, only
    shared CheckIDs are compared and schema changes are reported separately.
.PARAMETER AutoBaseline
    Automatically saves a dated snapshot after every run and compares against
    the most recent previous auto-snapshot for this tenant. No label management
    required. Ideal for scheduled assessments and continuous drift tracking.
.PARAMETER FailOn
    CI gate mode (#954). One or more of Critical, High, Medium, Low,
    Regression, Unknown. A severity fails the run on any unwaived Fail or Warning finding
    at that severity or worse. Regression fails the run when a check went from
    Pass to Fail or Warning since the previous baseline, and turns on
    -AutoBaseline when neither -AutoBaseline nor -CompareBaseline is given.
    Unknown fails the run when a check at the severity named could not be read.
    Without it, those checks are only counted. Findings covered by an active assessor decision (-AssessmentDecisionsPath)
    never block. The verdict is written to _Gate-Result.json.

    Exit codes under -NonInteractive (or any non-interactive host):
      0  gate passed
      1  run failure: the run threw or stopped early, no bridge JSON was
         produced, a collector failed or was skipped with an error, or a check
         that passed in the previous baseline can no longer be read
      2  unwaived findings at or above the severity threshold
      3  regressions against the previous baseline
    In an interactive session the run does not exit; the gate result object is
    returned instead, so `$r = Invoke-M365Assessment ... -FailOn High` works.
.PARAMETER AlertWebhook
    Incoming webhook URL that receives a drift and gate summary after the run:
    a Teams Workflows webhook (Power Automate "Post to a channel when a webhook
    request is received"), a Slack incoming webhook, or any endpoint that
    accepts JSON. Turns on -AutoBaseline when no baseline option is given, so
    there is a previous run to compare against. See docs/user/CICD.md.
.PARAMETER AlertWebhookType
    Payload format for -AlertWebhook: Auto (default; detected from the URL),
    Teams (Adaptive Card), Slack (Block Kit), or Generic (plain JSON summary).
.PARAMETER AlertOn
    When to post to -AlertWebhook. Change (default) posts only when there are
    regressions or the gate failed; Always posts after every run.
.PARAMETER ListBaselines
    Lists all saved baselines for the tenant (label, date, registry version,
    check count) and exits without running an assessment. Use -TenantId to
    scope results; omit to list baselines for all tenants.
.PARAMETER IncludeTrend
    Renders the Posture trend section in the HTML report when two or more
    baselines exist for the tenant. Off by default — baselines still auto-save
    for drift comparison, but the trend section appears only when the user
    explicitly opts in to longitudinal posture tracking.
.PARAMETER AssessmentDecisionsPath
    Validated, tenant-scoped JSON sidecar containing accepted risks and manual
    attestations. Raw observations remain unchanged. Export decisions from the
    HTML assessor panel, then pass the file on subsequent runs or regeneration.
    With -AutoBaseline you only need to pass a new or changed file: later runs use
    the decisions saved with the newest baseline of the same tenant and say so.
.PARAMETER SkipSavedDecisions
    Do not carry over the decisions saved with an earlier baseline when
    -AutoBaseline is on and -AssessmentDecisionsPath is not given.
.PARAMETER DecisionWarningDays
    Warn about, and mark in the report, decisions that expire within this many
    days. Default 30. Use 0 to turn the early warning off.
.PARAMETER OscalFramework
    Also export the results as an OSCAL 1.1.3 assessment-results document
    (#960): nist-800-53, fedramp, nist-800-171 and/or cmmc. Written to the assessment folder as
    _Assessment-OSCAL-<framework>.json before outputs are sealed. Equivalent to
    running Export-M365AssessmentOscal on the folder afterwards. See
    docs/user/OSCAL-EXPORT.md.
.PARAMETER HeadlineFramework
    Framework id(s) that headline the report's Executive Briefing first screen
    (e.g. 'cis-m365-v7', 'cmmc'). Validated against the framework definitions
    discovered in controls/frameworks/*.json; unknown ids abort the run with
    the list of valid ids. When omitted, the report defaults to the newest CIS
    Microsoft 365 benchmark present (cis-m365-v7, else cis-m365-v6). Viewers
    can still switch frameworks inside the report.
.PARAMETER ApplicableFramework
    Framework id(s) that apply to this organization, such as 'cis-m365-v7' and
    'soc2'. Open checks that map only to other frameworks leave the Briefing and
    the roadmap and get a list of their own. Critical checks and open Defender
    alerts always stay, and the pass rates still count every check. Without it,
    the report shows everything together. Uses the same ids as -HeadlineFramework.
.PARAMETER Sequential
    Collect one item at a time. App registration runs (certificate thumbprint,
    certificate file or client secret) otherwise collect in parallel, using up to
    six extra sessions with the same credentials. Other sign-in methods always
    collect one at a time. Results are the same either way.
.PARAMETER PreflightOnly
    Connect to selected services and verify access without running collectors.
    Returns a status, service results, issues and a Preflight_* folder with
    the log and _PermissionDeficits.json. Power BI, Power Platform and local
    Active Directory prerequisites require separate verification.
.PARAMETER DryRun
    Show a dry-run preview of what the assessment would do (sections,
    services, Graph scopes, check counts) without connecting or collecting
    data. Useful for validating configuration before a real run.
.PARAMETER ConnectionProfile
    Name of a saved connection profile from .m365assess.json. Use
    Save-M365ConnectionProfile to create profiles. The profile provides
    TenantId, ClientId, auth method, and other connection parameters.
.PARAMETER NonInteractive
    Suppresses all interactive prompts for module installation,
    and script unblocking. When a required module is missing or incompatible,
    the exact install/fix command is logged and the script exits with an error.
    When an optional module is missing (e.g., MicrosoftPowerBIMgmt), the
    dependent section is skipped with a warning and the assessment continues.
    Use this switch for CI/CD pipelines, scheduled tasks, and headless
    environments. Also triggered automatically when the session is not
    user-interactive ([Environment]::UserInteractive is false).
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com'

    Full assessment with interactive browser auth.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section All

    Full assessment including all opt-in sections (Inventory, ActiveDirectory,
    SOC2, ValueOpportunity).
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000' -CertificateThumbprint 'ABC123'

    App-only authentication using a certificate. Recommended for automation.
.EXAMPLE
    PS> Invoke-M365Assessment -ManagedIdentity -Section Tenant,Identity,Security

    Runs selected sections using Azure managed identity (no credentials needed).
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.us' -UseDeviceCode

    Device code auth — choose which browser profile to sign in with.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -QuickScan

    Critical and High checks only. Produces a compact triage report.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Comprehensive

    Collects everything and writes every output in one run. Add -DryRun to
    preview what it covers.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -AutoBaseline

    Runs assessment and auto-saves a dated snapshot. On subsequent runs,
    generates a drift report showing what changed since the last snapshot.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ClientId $appId -CertificateThumbprint $thumb -QuickScan -FailOn High,Regression -NonInteractive

    CI gate: exits 2 on any unwaived High or Critical finding, 3 on a
    regression since the previous run, 1 if the run itself failed, 0 otherwise.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -AutoBaseline -AlertWebhook $teamsWorkflowUrl

    Scheduled monitoring: posts a drift summary to a Teams channel when a
    check regressed since the previous run.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -ListBaselines

    Lists all saved baseline snapshots for the tenant without running an assessment.
.EXAMPLE
    PS> Invoke-M365Assessment -TenantId 'contoso.onmicrosoft.com' -Section Identity,Email -DryRun

    Dry-run preview: sections, services, Graph scopes, and check counts —
    no connections made, no data collected.
#>
#Requires -Version 7.6

# Self-bootstrap: load dependencies when run directly as a .ps1 (not via Import-Module).
# When dot-sourced by M365-Assess.psm1, InvocationName is '.' and this block is skipped.
if ($MyInvocation.InvocationName -ne '.') {
    Get-ChildItem -Path "$PSScriptRoot\Orchestrator\*.ps1" | ForEach-Object { . $_.FullName }
    . "$PSScriptRoot\Common\SecurityConfigHelper.ps1"
    . "$PSScriptRoot\Common\Resolve-DnsRecord.ps1"
    . "$PSScriptRoot\Common\Resolve-TenantIdentity.ps1"
    . "$PSScriptRoot\Common\Export-M365Remediation.ps1"
    . "$PSScriptRoot\Common\Export-OscalAssessmentResults.ps1"
    . "$PSScriptRoot\Orchestrator\Compare-M365Baseline.ps1"
    . "$PSScriptRoot\Setup\Grant-M365AssessConsent.ps1"
    . "$PSScriptRoot\Setup\Save-M365ConnectionProfile.ps1"
    . "$PSScriptRoot\Setup\Get-M365ConnectionProfile.ps1"
}

function Invoke-M365Assessment {
[CmdletBinding(DefaultParameterSetName = 'Interactive')]
param(
    [Parameter()]
    [ValidateSet('Tenant', 'Identity', 'Licensing', 'Email', 'Intune', 'Security', 'Collaboration',
                 'PowerBI', 'PowerPlatform', 'Hybrid', 'Inventory', 'ActiveDirectory', 'SOC2', 'ValueOpportunity', 'Compromise', 'All')]
    [string[]]$Section = @('Tenant', 'Identity', 'Licensing', 'Email', 'Intune', 'Security', 'Collaboration', 'PowerBI', 'PowerPlatform', 'Hybrid'),

    # TenantId: optional in interactive sets; mandatory in app-only sets where the
    # tenant cannot be inferred interactively. Must be listed explicitly in every
    # set — mixing named-set attributes with a bare [Parameter()] (__AllParameterSets)
    # causes parameter-set resolution failures in PowerShell 7.6+.
    [Parameter(ParameterSetName = 'AppOnlyCert',       Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlyCertObject', Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlyCertFile',   Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlySecret',     Mandatory)]
    [Parameter(ParameterSetName = 'Interactive')]
    [Parameter(ParameterSetName = 'DeviceCode')]
    [Parameter(ParameterSetName = 'ManagedIdentity')]
    [Parameter(ParameterSetName = 'SkipConnection')]
    [Parameter(ParameterSetName = 'ConnectionProfile')]
    [string]$TenantId,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputFolder = '.\M365-Assessment',

    [Parameter(ParameterSetName = 'SkipConnection', Mandatory)]
    [switch]$SkipConnection,

    [Parameter(ParameterSetName = 'AppOnlyCert',       Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlyCertObject', Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlyCertFile',   Mandatory)]
    [Parameter(ParameterSetName = 'AppOnlySecret',     Mandatory)]
    [string]$ClientId,

    [Parameter(ParameterSetName = 'AppOnlyCert', Mandatory)]
    [string]$CertificateThumbprint,

    # Portable app-only cert inputs -- work on Windows, Linux and macOS (unlike a bare
    # thumbprint for Exchange/Purview, which is resolved through the Windows cert store).
    [Parameter(ParameterSetName = 'AppOnlyCertObject', Mandatory)]
    [System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate,

    [Parameter(ParameterSetName = 'AppOnlyCertFile', Mandatory)]
    [string]$CertificatePath,

    [Parameter(ParameterSetName = 'AppOnlyCertFile')]
    [SecureString]$CertificatePassword,

    [Parameter(ParameterSetName = 'AppOnlySecret', Mandatory)]
    [SecureString]$ClientSecret,

    [Parameter()]
    [string]$UserPrincipalName,

    [Parameter(ParameterSetName = 'ManagedIdentity', Mandatory)]
    [switch]$ManagedIdentity,

    [Parameter(ParameterSetName = 'DeviceCode', Mandatory)]
    [switch]$UseDeviceCode,

    [Parameter()]
    [switch]$DisableWAM,

    [Parameter()]
    [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
    [string]$M365Environment = 'commercial',

    [Parameter()]
    [switch]$SkipPurview,

    [Parameter()]
    [switch]$OpenReport,

    [Parameter()]
    [ValidateSet('System', 'Neon', 'Console', 'Light', 'HighContrast')]
    [string]$ReportTheme = 'System',

    [Parameter()]
    [ValidateSet('Compact', 'Comfort')]
    [string]$ReportDensity = 'Compact',

    [Parameter()]
    [switch]$WhiteLabel,

    [Parameter()]
    [string]$LogoPath,

    [Parameter()]
    [string[]]$BrandColor,

    [Parameter()]
    [switch]$CompactReport,

    [Parameter()]
    [switch]$NonInteractive,

    [Parameter()]
    [switch]$QuickScan,

    [Parameter()]
    [switch]$Comprehensive,

    [Parameter()]
    [switch]$Sequential,

    [Parameter()]
    [switch]$DryRun,

    [Parameter()]
    [switch]$PreflightOnly,

    # Issue #809: -SaveBaseline is now a switch (was [string]). Pass it bare to
    # save under an auto-generated 'manual-<timestamp>' label, OR combine with
    # -BaselineLabel to use a custom label. Breaking change for callers that
    # previously did `-SaveBaseline 'mylabel'` -- migrate to
    # `-SaveBaseline -BaselineLabel 'mylabel'`.
    [Parameter()]
    [switch]$SaveBaseline,

    [Parameter()]
    [string]$BaselineLabel,

    [Parameter()]
    [string]$CompareBaseline,

    [Parameter()]
    [switch]$AutoBaseline,

    [Parameter()]
    [switch]$ListBaselines,

    # #954 -- CI gate mode and drift alerts
    [Parameter()]
    [ValidateSet('Critical', 'High', 'Medium', 'Low', 'Regression', 'Unknown')]
    [string[]]$FailOn,

    [Parameter()]
    [ValidateScript({ $_.Scheme -eq 'https' })]
    [uri]$AlertWebhook,

    [Parameter()]
    [ValidateSet('Auto', 'Teams', 'Slack', 'Generic')]
    [string]$AlertWebhookType = 'Auto',

    [Parameter()]
    [ValidateSet('Change', 'Always')]
    [string]$AlertOn = 'Change',

    [Parameter()]
    [switch]$IncludeTrend,

    # D4 #788 -- sanitized evidence package mode
    [Parameter()]
    [switch]$EvidencePackage,

    [Parameter()]
    [switch]$Redact,

    # Directory audit lookback for the opt-in Compromise section.
    [Parameter()]
    [ValidateRange(1, 90)]
    [int]$CompromiseLookbackDays = 30,

    # #963 -- framework id(s) that headline the Executive Briefing first screen.
    # Completer offers the JSON basenames (= framework ids by convention);
    # hard validation against Import-FrameworkDefinitions happens in the body.
    [Parameter()]
    [ArgumentCompleter({
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        $root = Split-Path -Parent $PSCommandPath
        $fwPath = Join-Path -Path $root -ChildPath 'controls/frameworks'
        if (Test-Path -Path $fwPath) {
            Get-ChildItem -Path $fwPath -Filter '*.json' |
                ForEach-Object { $_.BaseName } |
                Where-Object { $_ -like "$wordToComplete*" } |
                ForEach-Object {
                    [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
                }
        }
    })]
    [string[]]$HeadlineFramework,

    # #1468 -- framework id(s) that apply. Other checks leave the Briefing and the roadmap.
    [Parameter()]
    [ArgumentCompleter({
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        $fwPath = Join-Path -Path (Split-Path -Parent $PSCommandPath) -ChildPath 'controls/frameworks'
        if (Test-Path -Path $fwPath) {
            (Get-ChildItem -Path $fwPath -Filter "$wordToComplete*.json").BaseName |
                ForEach-Object { [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_) }
        }
    })]
    [string[]]$ApplicableFramework,

    [Parameter()]
    [string]$AssessmentDecisionsPath,

    [Parameter()]
    [switch]$SkipSavedDecisions,

    [Parameter()]
    [ValidateRange(0,366)]
    [int]$DecisionWarningDays = 30,

    # #960 -- OSCAL assessment-results export
    [Parameter()]
    [ValidateSet('nist-800-53', 'fedramp', 'nist-800-171', 'cmmc')]
    [string[]]$OscalFramework,

    [Parameter(ParameterSetName = 'ConnectionProfile', Mandatory)]
    [ArgumentCompleter({
        param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
        $root = Split-Path -Parent $PSCommandPath
        $configPath = Join-Path -Path $root -ChildPath '.m365assess.json'
        if (Test-Path -Path $configPath) {
            try {
                $config = Get-Content -Path $configPath -Raw | ConvertFrom-Json -AsHashtable
                $profiles = if ($config.ContainsKey('profiles')) { $config['profiles'] } else { @{} }
                $profiles.Keys | Where-Object { $_ -like "$wordToComplete*" } | ForEach-Object {
                    [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $profiles[$_]['tenantId'])
                }
            }
            catch { Write-Verbose "Profile completer: $_" }
        }
    })]
    [string]$ConnectionProfile,

    [switch]$SharePointReview,
    [switch]$SharePointResolveAccess,
    [switch]$SharePointReadSitePolicy,

    [ValidateNotNullOrEmpty()]
    [string]$SharePointReportPath,

    [ValidateRange(1,2147483647)]
    [int]$SharePointInspectSites,

    [switch]$SharePointInspectAll,

    [ValidateRange(1,25)]
    [int]$SharePointBatchSize = 25,

    [switch]$SharePointSelectSites,

    [ValidateNotNullOrEmpty()]
    [ValidateCount(1,25)]
    [string[]]$SharePointSiteUrl,

    [ValidateNotNullOrEmpty()]
    [ValidateCount(1,25)]
    [string[]]$SharePointSiteId,

    [ValidateCount(1,50)]
    [string[]]$SharePointLibraryId,

    [switch]$SharePointIncludeFiles,

    [switch]$SharePointSkipInherited,

    [ValidateRange(1,20000)]
    [int]$SharePointMaxItems = 500,

    [ValidateRange(1,25000)]
    [int]$SharePointMaxRequests = 1000,

    [ValidateRange(1,1800)]
    [int]$SharePointMaxSeconds = 120,

    [ValidateSet('Full','Lightweight','Legacy')]
    [string]$ReportMode = 'Full',

    [Parameter(DontShow)]
    [switch]$CandidateReport,

    [Parameter(DontShow)]
    [switch]$IncludeReportSources
)

$ErrorActionPreference = 'Stop'

if ($PreflightOnly -and ($SkipConnection -or $DryRun -or $FailOn -or $AlertWebhook -or
        $ListBaselines -or $AutoBaseline -or $CompareBaseline -or $SaveBaseline)) {
    throw '-PreflightOnly requires a connection and cannot be combined with -DryRun, -SkipConnection, baselines, gates or webhooks.'
}

# #954: the whole run sits in try/finally so -FailOn can turn any outcome,
# including an early return or a thrown error, into a documented exit code.
$gateRunError = ''
$gateResult = $null
$gateRunRecord = $null
$gateNotApplicable = $false
$assessmentFolder = $null
$parallel = $null
$script:Milestones = $null
try {

# A regression gate or a drift alert needs a previous run to compare against.
if (($FailOn -contains 'Regression' -or $AlertWebhook) -and -not $AutoBaseline -and -not $CompareBaseline) {
    $AutoBaseline = [switch]$true
    Write-Verbose 'Enabling -AutoBaseline for -FailOn Regression / -AlertWebhook.'
}

# ------------------------------------------------------------------
# Version — read from module manifest (single source of truth)
# ------------------------------------------------------------------
$projectRoot = if ($PSCommandPath) { Split-Path -Parent $PSCommandPath } else { $PSScriptRoot }
$script:AssessmentVersion = (Import-PowerShellDataFile -Path "$projectRoot/M365-Assess.psd1").ModuleVersion
. (Join-Path $projectRoot 'Common/ReportSources.ps1')
$modeSelected = $PSBoundParameters.ContainsKey('ReportMode') -or $PSBoundParameters.ContainsKey('CandidateReport') -or $PSBoundParameters.ContainsKey('IncludeReportSources')
$ReportMode = Resolve-AssessmentReportMode -Arguments $PSBoundParameters

# Check the report logo before a long run, and pin its path to the current location.
if ($LogoPath) {
    . (Join-Path -Path $projectRoot -ChildPath 'Common/TenantLogo.ps1')
    $LogoPath = Resolve-ReportLogo -Path $LogoPath -WhiteLabel:$WhiteLabel -ReportMode $ReportMode
}
if ($BrandColor) {
    . (Join-Path -Path $projectRoot -ChildPath 'Common/ReportBrand.ps1')
    $BrandColor = Resolve-ReportBrandColor -Color $BrandColor -WhiteLabel:$WhiteLabel -ReportMode $ReportMode
}

# #963, #1468: fail fast on unknown framework ids, before any connection work
if ($HeadlineFramework -or $ApplicableFramework) {
    . (Join-Path -Path $projectRoot -ChildPath 'Common/Import-FrameworkDefinitions.ps1')
    $validHeadlineIds = @((Import-FrameworkDefinitions -FrameworksPath (Join-Path -Path $projectRoot -ChildPath 'controls/frameworks')).frameworkId)
    $unknownHeadline = @($HeadlineFramework | Where-Object { $_ -notin $validHeadlineIds })
    if ($unknownHeadline.Count -gt 0) {
        throw "Unknown -HeadlineFramework id(s): $($unknownHeadline -join ', '). Valid ids: $($validHeadlineIds -join ', ')"
    }
    $unknownApplicable = @($ApplicableFramework | Where-Object { $_ -and $_ -notin $validHeadlineIds })
    if ($unknownApplicable.Count -gt 0) {
        throw "Unknown -ApplicableFramework id(s): $($unknownApplicable -join ', '). Valid ids: $($validHeadlineIds -join ', ')"
    }
}

# Fail fast on a missing or malformed -AssessmentDecisionsPath, before any
# connection work. The tenant match is checked after collection, once the
# tenant GUID is known; a mismatch there skips the decisions, not the reports.
if ($AssessmentDecisionsPath) {
    . (Join-Path -Path $projectRoot -ChildPath 'Common/AssessmentDecisions.ps1')
    $null = Import-AssessmentDecisions -Path $AssessmentDecisionsPath -SkipTenantCheck
}


# When invoked directly (not via module), load internal dependencies
if (-not (Get-Command -Name Show-InteractiveWizard -ErrorAction SilentlyContinue)) {
    Get-ChildItem -Path (Join-Path $projectRoot 'Orchestrator') -Filter '*.ps1' |
        ForEach-Object { . $_.FullName }
}
# Show-InteractiveWizard -- extracted to Orchestrator/Show-InteractiveWizard.ps1
# Resolve-M365Environment -- extracted to Orchestrator/Resolve-M365Environment.ps1

# ------------------------------------------------------------------
# Detect interactive mode: no connection parameters supplied
# The wizard should launch whenever the user hasn't told us HOW to
# connect (TenantId, SkipConnection, or app-only auth). Passing
# -Section alone should still trigger the wizard for tenant input.
# ------------------------------------------------------------------
$launchWizard = -not $PSBoundParameters.ContainsKey('TenantId') -and
                -not $PSBoundParameters.ContainsKey('SkipConnection') -and
                -not $PSBoundParameters.ContainsKey('ClientId') -and
                -not $PSBoundParameters.ContainsKey('ManagedIdentity') -and
                -not $PSBoundParameters.ContainsKey('ConnectionProfile')

if ($PreflightOnly -and $launchWizard) {
    throw 'Use -TenantId, -ConnectionProfile or -ManagedIdentity for preflight.'
}

if ($launchWizard -and [Environment]::UserInteractive) {
    try {
        $wizSplat = @{}
        if ($PSBoundParameters.ContainsKey('Section')) {
            $wizSplat['PreSelectedSections'] = $Section
        }
        if ($PSBoundParameters.ContainsKey('OutputFolder')) {
            $wizSplat['PreSelectedOutputFolder'] = $OutputFolder
        }
        if ($modeSelected) { $wizSplat['PreSelectedReportMode'] = $ReportMode }
        if ($Comprehensive) { $wizSplat['Comprehensive'] = $true }
        $wizardParams = Show-InteractiveWizard @wizSplat
    }
    catch {
        Write-Warning "Interactive wizard failed: $($_.Exception.Message)"
        Write-Host ''
        Write-Host '  Run with parameters instead:' -ForegroundColor Yellow
        Write-Host '    ./Invoke-M365Assessment.ps1 -TenantId "contoso.onmicrosoft.com"' -ForegroundColor Cyan
        Write-Host ''
        Write-Host '  For full usage: Get-Help ./Invoke-M365Assessment.ps1 -Full' -ForegroundColor Gray
        return
    }

    if ($null -eq $wizardParams) {
        return
    }

    if (!$PSBoundParameters.ContainsKey('SharePointReview') -and $wizardParams.SharePointReview) { $SharePointReview = $true }
    if (!$PSBoundParameters.ContainsKey('SharePointResolveAccess') -and $wizardParams.SharePointResolveAccess) { $SharePointResolveAccess = $true }
    if (!$PSBoundParameters.ContainsKey('SharePointReadSitePolicy') -and $wizardParams.SharePointReadSitePolicy) { $SharePointReadSitePolicy = $true }
    if (!$SharePointReportPath -and $wizardParams.SharePointReportPath) { $SharePointReportPath = $wizardParams.SharePointReportPath }
    if (!$SharePointSiteId -and !$SharePointSiteUrl -and !$SharePointSelectSites -and !$SharePointInspectSites -and !$SharePointInspectAll) {
        if ($wizardParams.SharePointSiteId) { $SharePointSiteId = $wizardParams.SharePointSiteId }
        if ($wizardParams.SharePointSiteUrl) { $SharePointSiteUrl = $wizardParams.SharePointSiteUrl }
        if ($wizardParams.SharePointSelectSites) { $SharePointSelectSites = $true }
        if ($wizardParams.SharePointInspectAll) { $SharePointInspectAll = $true }
        if ($wizardParams.SharePointInspectSites) { $SharePointInspectSites = $wizardParams.SharePointInspectSites }
    }
    if (!$modeSelected -and $wizardParams['ReportMode']) { $ReportMode = $wizardParams['ReportMode'] }
    if (!$AssessmentDecisionsPath -and $wizardParams['AssessmentDecisionsPath']) { $AssessmentDecisionsPath = $wizardParams['AssessmentDecisionsPath'] }

    # Override script parameters with wizard selections, but preserve
    # any values the user already provided on the command line
    if (-not $PSBoundParameters.ContainsKey('Section')) {
        $Section = $wizardParams['Section']
    }
    if (-not $PSBoundParameters.ContainsKey('OutputFolder')) {
        $OutputFolder = $wizardParams['OutputFolder']
    }

    if ($wizardParams.ContainsKey('TenantId')) {
        $TenantId = $wizardParams['TenantId']
    }
    if ($wizardParams.ContainsKey('SkipConnection')) {
        $SkipConnection = [switch]$true
    }
    if ($wizardParams.ContainsKey('ClientId')) {
        $ClientId = $wizardParams['ClientId']
    }
    if ($wizardParams.ContainsKey('CertificateThumbprint')) {
        $CertificateThumbprint = $wizardParams['CertificateThumbprint']
    }
    if ($wizardParams['UseDeviceCode']) {
        $UseDeviceCode = [switch]$true
    }
    if ($wizardParams.ContainsKey('UserPrincipalName')) {
        $UserPrincipalName = $wizardParams['UserPrincipalName']
    }

    # Explicit command-line choices, including false switches, take priority.
    if ($wizardParams['CompactReport'] -and -not $PSBoundParameters.ContainsKey('CompactReport')) {
        $CompactReport = [switch]$true
    }
    if ($wizardParams['Comprehensive'] -and -not $PSBoundParameters.ContainsKey('Comprehensive')) {
        $Comprehensive = [switch]$true
    }
    if ($wizardParams['QuickScan'] -and -not $PSBoundParameters.ContainsKey('QuickScan')) {
        $QuickScan = [switch]$true
    }
    if ($wizardParams.ContainsKey('ConnectionProfile') -and -not $PSBoundParameters.ContainsKey('ConnectionProfile')) {
        $ConnectionProfile = $wizardParams['ConnectionProfile']
    }
}

# ------------------------------------------------------------------
# Load connection profile (if specified)
# ------------------------------------------------------------------
if ($ConnectionProfile) {
    $profileHelper = Join-Path -Path $projectRoot -ChildPath 'Setup\Get-M365ConnectionProfile.ps1'
    if (Test-Path -Path $profileHelper) {
        . $profileHelper
        $loadedProfile = Get-M365ConnectionProfile -ProfileName $ConnectionProfile
        if ($loadedProfile) {
            if (-not $TenantId) { $TenantId = $loadedProfile.TenantId }
            if ($loadedProfile.ClientId -and -not $ClientId) { $ClientId = $loadedProfile.ClientId }
            if ($loadedProfile.Thumbprint -and -not $CertificateThumbprint) { $CertificateThumbprint = $loadedProfile.Thumbprint }
            if ($loadedProfile.UPN -and -not $UserPrincipalName) { $UserPrincipalName = $loadedProfile.UPN }
            if ($loadedProfile.Environment -and -not $PSBoundParameters.ContainsKey('M365Environment')) {
                $M365Environment = $loadedProfile.Environment
            }
            if ($loadedProfile.AuthMethod -eq 'DeviceCode' -and -not $UseDeviceCode) { $UseDeviceCode = [switch]$true }
            if ($loadedProfile.AuthMethod -eq 'ManagedIdentity' -and -not $ManagedIdentity) { $ManagedIdentity = [switch]$true }

            # Update last used timestamp
            $saveHelper = Join-Path -Path $projectRoot -ChildPath 'Setup\Save-M365ConnectionProfile.ps1'
            $configPath = Join-Path -Path $projectRoot -ChildPath '.m365assess.json'
            if (-not $PreflightOnly -and (Test-Path -Path $configPath) -and (Test-Path -Path $saveHelper)) {
                try {
                    $config = Get-Content -Path $configPath -Raw | ConvertFrom-Json -AsHashtable
                    if ($config.ContainsKey('profiles') -and $config['profiles'].ContainsKey($ConnectionProfile)) {
                        $config['profiles'][$ConnectionProfile]['lastUsed'] = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                        $config | ConvertTo-Json -Depth 5 | Set-Content -Path $configPath -Encoding UTF8
                    }
                }
                catch { Write-Verbose "Could not update lastUsed timestamp: $_" }
            }

            Write-Host ''
            Write-Host "  Connection profile: $ConnectionProfile ($TenantId)" -ForegroundColor Cyan
        }
        else {
            Write-Error "Connection profile '$ConnectionProfile' not found. Use Get-M365ConnectionProfile to list available profiles."
            return
        }
    }
}

# ------------------------------------------------------------------
# Auto-detect saved credentials from .m365assess.json or cert store
# When TenantId is known but no auth params provided, check for saved
# credentials from a previous Setup run. This enables zero-config
# repeat runs: just provide -TenantId and the rest is automatic.
# ------------------------------------------------------------------
if ($TenantId -and -not $ClientId -and -not $CertificateThumbprint -and
    -not $ManagedIdentity -and -not $UseDeviceCode -and -not $SkipConnection -and
    -not $ClientSecret) {

    $autoDetected = $false

    # Strategy 1: Check .m365assess.json config file
    $configPath = Join-Path $projectRoot '.m365assess.json'
    if (Test-Path $configPath) {
        try {
            $savedConfig = Get-Content -Path $configPath -Raw | ConvertFrom-Json -AsHashtable
            if ($savedConfig.ContainsKey($TenantId)) {
                $entry = $savedConfig[$TenantId]
                $savedThumbprint = $entry['thumbprint']
                # Verify the certificate still exists in the user's cert store
                $savedCert = Get-Item "Cert:\CurrentUser\My\$savedThumbprint" -ErrorAction SilentlyContinue
                if ($savedCert) {
                    $ClientId = $entry['clientId']
                    $CertificateThumbprint = $savedThumbprint
                    $autoDetected = $true
                    $appLabel = if ($entry['appName']) { " ($($entry['appName']))" } else { '' }
                    Write-Verbose "Auto-detected saved credentials for $TenantId$appLabel"
                }
                else {
                    Write-Verbose "Saved cert $savedThumbprint for $TenantId not found in cert store -- skipping auto-detect"
                }
            }
        }
        catch {
            Write-Verbose "Could not read .m365assess.json: $_"
        }
    }

    # Strategy 2: Cert store auto-detect (CN=M365-Assess-{TenantId})
    if (-not $autoDetected) {
        $certSubject = "CN=M365-Assess-$TenantId"
        $matchingCerts = @(Get-ChildItem -Path 'Cert:\CurrentUser\My' -ErrorAction SilentlyContinue |
            Where-Object { $_.Subject -eq $certSubject -and $_.NotAfter -gt (Get-Date) } |
            Sort-Object -Property NotAfter -Descending)
        if ($matchingCerts.Count -gt 0) {
            $detectedCert = $matchingCerts[0]
            $CertificateThumbprint = $detectedCert.Thumbprint
            # Try to find the ClientId from the config file or leave it for manual entry
            if ($savedConfig -and $savedConfig.ContainsKey($TenantId)) {
                $ClientId = $savedConfig[$TenantId]['clientId']
                $autoDetected = $true
                Write-Verbose "Auto-detected cert $certSubject (thumbprint: $CertificateThumbprint) with saved ClientId"
            }
            else {
                Write-Verbose "Found cert $certSubject but no saved ClientId -- certificate auth requires -ClientId"
                $CertificateThumbprint = $null  # Reset -- can't use without ClientId
            }
        }
    }
}


# Assessment helpers (8 functions) -- extracted to Orchestrator/AssessmentHelpers.ps1

# Section maps -- extracted to Orchestrator/AssessmentMaps.ps1
$maps = Get-AssessmentMaps
$sectionServiceMap = $maps.SectionServiceMap
if ($SkipPurview) {
    # Mixed sections such as SOC2 also connect at the section level.
    foreach ($key in @($sectionServiceMap.Keys)) {
        if ('Purview' -in $sectionServiceMap[$key]) {
            $sectionServiceMap[$key] = @($sectionServiceMap[$key] | Where-Object { $_ -ne 'Purview' })
        }
    }
}
$sectionScopeMap   = $maps.SectionScopeMap
$sectionModuleMap  = $maps.SectionModuleMap
$collectorMap      = $maps.CollectorMap
$dnsCollector      = $maps.DnsCollector
if ($QuickScan) {
    foreach ($key in @($collectorMap.Keys)) {
        $collectorMap[$key] = @($collectorMap[$key] | Where-Object { -not $_.SkipInQuickScan })
    }
}

# ------------------------------------------------------------------
# Comprehensive — turn on every section, review and output not set by the caller
# ------------------------------------------------------------------
if ($Comprehensive) {
    if ($QuickScan) { throw 'Choose -Comprehensive or -QuickScan. A quick scan leaves out checks that a comprehensive run collects.' }
    $sitePolicyModule = Get-Module -Name 'Microsoft.Online.SharePoint.PowerShell'
    $comprehensiveOptions = @{
        BoundParameters          = $PSBoundParameters
        Section                  = $Section
        ReportMode               = $ReportMode
        SitePolicyAvailable      = [bool]$sitePolicyModule
        ActiveDirectoryAvailable = [bool](Get-Module -Name 'ActiveDirectory' -ListAvailable)
    }
    $comprehensivePlan = Get-ComprehensiveOption @comprehensiveOptions
    foreach ($setting in $comprehensivePlan.Settings.GetEnumerator()) {
        Set-Variable -Name $setting.Key -Value $setting.Value
    }
}

# ------------------------------------------------------------------
# Section 'All' — expand shorthand to full section list
# ------------------------------------------------------------------
# Sections named alongside 'All' (e.g. Compromise, which 'All' never implies) are kept.
$Section = @(Resolve-AssessmentSection -Section $Section)
$quickSharePoint = $false
if ($QuickScan -and -not $SharePointReview) {
    $quickSettings = Get-QuickSharePointOption -BoundParameters $PSBoundParameters -Section $Section -ReportMode $ReportMode
    $quickSharePoint = $quickSettings.Count -gt 0
    foreach ($setting in $quickSettings.GetEnumerator()) {
        Set-Variable -Name $setting.Key -Value $setting.Value
    }
}
$automaticReview = $SharePointInspectAll -or $SharePointInspectSites
$discoverSelection = $SharePointSelectSites -or $automaticReview
$explicitCount = $SharePointSiteId.Count + $SharePointSiteUrl.Count
if (($SharePointInspectAll -and $SharePointInspectSites) -or ($SharePointSelectSites -and $automaticReview) -or ($discoverSelection -and $explicitCount)) {
    throw 'Choose one site selection method. Use -SharePointInspectAll, -SharePointInspectSites, -SharePointSelectSites or explicit site URLs and IDs.'
}
if ($PSBoundParameters.ContainsKey('SharePointBatchSize') -and !$automaticReview) {
    throw 'Use -SharePointBatchSize with -SharePointInspectAll or -SharePointInspectSites.'
}
if ($SharePointSelectSites -and ($NonInteractive -or ![Environment]::UserInteractive)) {
    throw 'The SharePoint site picker needs an interactive console. Use -SharePointInspectSites for unattended discovery.'
}
if ($explicitCount -gt 25) { throw 'Specify at most 25 SharePoint site URLs and IDs combined.' }
if ($SharePointSiteUrl) {
    . (Join-Path -Path $projectRoot -ChildPath 'Collaboration/SharePointReviewGraph.ps1')
    foreach ($url in $SharePointSiteUrl) { $null = ConvertTo-ReviewSiteAddress -Value $url }
}
$targetedReview = $discoverSelection -or $explicitCount
if (($SharePointReadSitePolicy -or $SharePointLibraryId -or $SharePointIncludeFiles -or $SharePointSkipInherited) -and !$targetedReview) {
    throw 'Select sites with -SharePointInspectAll, -SharePointInspectSites, -SharePointSelectSites, -SharePointSiteUrl or -SharePointSiteId for policy, library or file inspection.'
}
if ($discoverSelection -or $SharePointReportPath -or ($SharePointResolveAccess -and !$targetedReview)) { $SharePointReview = $true }
$collectReviewEvidence = $targetedReview -or $SharePointReportPath -or $SharePointResolveAccess
$reviewEnabled = $SharePointReview -or $targetedReview
$reviewTenant = $null
if ($reviewEnabled) {
    . (Join-Path -Path $projectRoot -ChildPath 'Orchestrator/Invoke-SharePointReview.ps1')
    if ('Collaboration' -in $Section) { $sectionScopeMap.Collaboration += 'Policy.Read.All' }
    if ('Collaboration' -notin $Section -and 'Inventory' -notin $Section) {
        throw 'Include Collaboration or Inventory to run a SharePoint review.'
    }
    if ($ReportMode -eq 'Legacy') { throw 'SharePoint review requires Full or Lightweight report mode.' }
    if ($SharePointReview -and 'Inventory' -notin $Section) {
        # Reuse the registered collector without enabling unrelated inventories.
        $collectorMap.Collaboration += @($collectorMap.Inventory | Where-Object { $_.Name -eq '31-SharePoint-Inventory' })
        $sectionScopeMap.Collaboration += 'Reports.Read.All'
        if ($CertificateThumbprint -or $ManagedIdentity -or $Certificate -or $CertificatePath -or $ClientSecret) {
            $sectionScopeMap.Collaboration += 'Sites.Read.All'
        }
    }
    if ($targetedReview -and 'Inventory' -notin $Section) { $sectionScopeMap.Collaboration += 'Sites.Read.All' }
    if ($SharePointResolveAccess) {
        if ('Inventory' -notin $Section) {
            $sectionScopeMap.Collaboration += 'User.Read.All'
            if ('Identity' -notin $Section) { $sectionScopeMap.Collaboration += 'GroupMember.Read.All' }
            if ($SharePointReportPath) { $sectionScopeMap.Collaboration += 'Sites.Read.All' }
        }
        Write-Host 'Directory review reads owner accounts and observed groups. Each batch covers up to 25 sites, 250 groups, 6 levels and 5,000 member records. Owner and group names and opaque member IDs are private.'
    }
    if ($SharePointReadSitePolicy) {
        Write-Host 'Using the existing SharePoint Online Management Shell connection for selected site properties. Directory verification also reads available site admin and SharePoint group lists.'
    }
    if (!$automaticReview -and ($SharePointResolveAccess -or $SharePointReadSitePolicy)) {
        Write-Host "Shared limit of $SharePointMaxRequests read requests or $SharePointMaxSeconds seconds."
    }
    if ($targetedReview) {
        $selection = if ($SharePointSelectSites) { 'choose up to 25 sites after discovery' }
            elseif ($SharePointInspectAll) { 'all eligible discovered sites' }
            elseif ($SharePointInspectSites) { "up to $SharePointInspectSites discovered sites" }
            else { "$explicitCount selected site(s)" }
        if ($quickSharePoint) {
            Write-Host 'Quick SharePoint check: the limits below apply to each site.'
        }
        elseif ($automaticReview) {
            $selection += ", higher sharing risk first, up to $SharePointBatchSize sites per batch"
            Write-Host 'Limits restart for each batch. A large inventory can take hours. Coverage records show the scan order and reasons.'
        }
        if ($discoverSelection) {
            Write-Host 'If usage reports provide no site identities, delegated discovery will try Graph site search. Search results cover only sites visible to the caller.'
        }
        Write-Host "SharePoint review: $selection, up to $SharePointMaxItems items, $SharePointMaxRequests requests or $SharePointMaxSeconds seconds. File metadata: $([bool]$SharePointIncludeFiles). Skip inherited items: $([bool]$SharePointSkipInherited). No file contents."
    }
    if ($SharePointReportPath) { Write-Host 'Reading local SharePoint reports. Only normalized evidence enters the assessment.' }
    Write-Host 'Site and permission records are private. Review SharePoint > Coverage for scope and limitations.'
}
# A tenant the review can't verify stops a requested review, but comprehensive and
# quick runs drop only the review and keep the rest of the assessment.
$skipSharePointReview = {
    param([string]$Reason)
    if (-not $Comprehensive -and -not $quickSharePoint) { throw $Reason }
    $message = "SharePoint review skipped: $Reason"
    Write-Warning $message
    Write-AssessmentLog -Level WARN -Message $message -Section 'Collaboration'
    $summaryResults.Add([PSCustomObject]@{
        Section   = 'Collaboration'
        Collector = 'SharePoint review'
        FileName  = '31b-SharePoint-Review.csv'
        Status    = 'Skipped'
        Items     = 0
        Duration  = '00:00'
        Error     = $Reason
    })
}


# ------------------------------------------------------------------
# ListBaselines — display saved snapshots and exit (no assessment)
# ------------------------------------------------------------------
if ($ListBaselines) {
    $gateNotApplicable = $true
    $baselineRoot = Join-Path -Path $OutputFolder -ChildPath 'Baselines'
    if (-not (Test-Path -Path $baselineRoot)) {
        Write-Host "No baselines found at '$baselineRoot'." -ForegroundColor Yellow
        return
    }
    $manifests = Get-ChildItem -Path $baselineRoot -Recurse -Filter 'manifest.json' |
        Where-Object { -not $TenantId -or $_.FullName -match [regex]::Escape($TenantId) }
    if ($manifests.Count -eq 0) {
        Write-Host "No baselines found$(if ($TenantId) { " for tenant '$TenantId'" })." -ForegroundColor Yellow
        return
    }
    $rows = foreach ($m in $manifests | Sort-Object LastWriteTime -Descending) {
        try { $data = Get-Content -Path $m.FullName -Raw | ConvertFrom-Json } catch { continue }
        [PSCustomObject]@{
            Label             = $data.Label
            SavedAt           = $data.SavedAt
            RegistryVersion   = $data.RegistryVersion
            AssessmentVersion = $data.AssessmentVersion
            CheckCount        = $data.CheckCount
            TenantId          = $data.TenantId
        }
    }
    $rows | Format-Table -AutoSize
    return
}

# ------------------------------------------------------------------
# Auto-detect cloud environment (when not explicitly specified)
# ------------------------------------------------------------------
if ($TenantId -and -not $PSBoundParameters.ContainsKey('M365Environment') -and -not ($ConnectionProfile -and $loadedProfile.Environment)) {
    $detectedEnv = Resolve-M365Environment -TenantId $TenantId
    if ($detectedEnv -and $detectedEnv -ne $M365Environment) {
        $envDisplayNames = @{
            'commercial' = 'Commercial'
            'gcc'        = 'GCC'
            'gcchigh'    = 'GCC High'
            'dod'        = 'DoD'
        }
        $M365Environment = $detectedEnv
        Write-Host ''
        Write-Host "  Cloud environment detected: $($envDisplayNames[$detectedEnv])" -ForegroundColor Cyan
        if ($detectedEnv -eq 'gcchigh') {
            Write-Warning 'GCC High and DoD share the same pre-authentication endpoint signals. If this is a DoD tenant, re-run with -M365Environment dod.'
        }
    }
}

# ------------------------------------------------------------------
# Create timestamped output folder
# ------------------------------------------------------------------
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'

# Extract domain prefix for folder/file naming (Phase A: from TenantId)
# Handles onmicrosoft domains (extract prefix) and custom domains (extract label before first dot).
# GUIDs are left empty — Phase B resolves them after Graph connects.
$script:domainPrefix = ''
if ($TenantId -match '^([^.]+)\.onmicrosoft\.(com|us)$') {
    $script:domainPrefix = $Matches[1]
}
elseif ($TenantId -match '^([^.]+)\.' -and $TenantId -notmatch '^[0-9a-f]{8}-') {
    $script:domainPrefix = $Matches[1]
}

$folderSuffix = if ($script:domainPrefix) { "_$($script:domainPrefix)" } else { '' }
# Keep access previews out of assessment history and baseline discovery.
if ($PreflightOnly) {
    $assessmentFolder = Join-Path -Path $OutputFolder -ChildPath "Preflight_${timestamp}_$([guid]::NewGuid().ToString('N').Substring(0,8))"
}
else {
    $assessmentFolder = Join-Path -Path $OutputFolder -ChildPath "Assessment_${timestamp}${folderSuffix}"
}
# Connect-RequiredService (Phase B) may rename this folder once the tenant domain is
# known and records the new path in $script:assessmentFolder. Seed it here so a value
# from an earlier run in the same session is never picked up, and re-read it after
# every Connect-RequiredService call below (#1070).
$script:assessmentFolder = $assessmentFolder

try {
    $null = New-Item -Path $assessmentFolder -ItemType Directory -Force
}
catch {
    Write-Error "Failed to create output folder '$assessmentFolder': $_"
    return
}

# ------------------------------------------------------------------
# Initialize log file
# ------------------------------------------------------------------
$logFileSuffix = if ($script:domainPrefix) { "_$($script:domainPrefix)" } else { '' }
$script:logFileName = "_Assessment-Log${logFileSuffix}.txt"
$script:logFilePath = Join-Path -Path $assessmentFolder -ChildPath $script:logFileName
$logHeaderLines = @(
    ('=' * 80)
    '  M365 Environment Assessment Log'
    "  Version:  v$script:AssessmentVersion"
    "  Started:  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    "  Tenant:   $TenantId"
    "  Cloud:    $M365Environment"
    "  Domain:   $($script:domainPrefix)"
)
$logHeaderLines += @(
    "  Sections: $($Section -join ', ')"
    ('=' * 80)
    ''
)
$logHeader = $logHeaderLines
Set-Content -Path $script:logFilePath -Value ($logHeader -join "`n") -Encoding UTF8
Write-AssessmentLog -Level INFO -Message "Assessment started. Output folder: $assessmentFolder"

# ------------------------------------------------------------------
# Show assessment header
# ------------------------------------------------------------------
Show-AssessmentHeader -TenantName $TenantId -OutputPath $assessmentFolder -LogPath $script:logFilePath -Version $script:AssessmentVersion

# ------------------------------------------------------------------
# Prepare service connections (lazy — connected per-section as needed)
# ------------------------------------------------------------------
$connectedServices = [System.Collections.Generic.HashSet[string]]::new()  # used by Connect-RequiredService via scope
$failedServices = [System.Collections.Generic.HashSet[string]]::new()
$workloadAccess = [ordered]@{}
$script:assessmentDirectoryRoles = $null
$script:tenantLicenses = $null
$serviceSignIns = [ordered]@{}  # service -> sign-in outcome, for the report's Permissions tab
$assessmentEvidence = @{} # Fresh evidence for this invocation; shared with connection helper.
$script:resolvedTenantId = $null
$script:resolvedTenantDomain = $null
$script:resolvedTenantDisplayName = $null
$script:graphPermissionsChecked = $false
$script:tenantLicensesResolved = $false
# The module keeps these between runs. Without a reset, a run that cannot reach
# Exchange Online would check the previous tenant's domains (#1432).
$script:cachedAcceptedDomains = $null
$script:cachedDkimConfigs = $null
$script:graphVerifiedDomains = $null
$script:dnsPrefetchJobs = $null

# ------------------------------------------------------------------
# Module compatibility check — Graph SDK and EXO ship conflicting
# versions of Microsoft.Identity.Client (MSAL). Incompatible combos
# cause silent auth failures with no useful error message.
# ------------------------------------------------------------------

# Module compatibility check -- extracted to Orchestrator/Test-ModuleCompatibility.ps1
if (-not $SkipConnection) {
    $modResult = Test-ModuleCompatibility -Section $Section -SectionServiceMap $sectionServiceMap -NonInteractive:$NonInteractive -SkipDLP:$SkipPurview -CheckOnly:$PreflightOnly
    if (-not $modResult.Passed) { return }
    $Section = $modResult.Section

    # Pre-compute combined Graph scopes across all selected sections
    # (Graph scopes must be requested at initial connection time)
    $graphScopes = @()
    foreach ($s in $Section) {
        if ($sectionScopeMap.ContainsKey($s)) {
            $graphScopes += $sectionScopeMap[$s]
        }
    }
    $graphScopes = $graphScopes | Select-Object -Unique

    # Resolve Connect-Service script path
    $connectServicePath = Join-Path -Path $projectRoot -ChildPath 'Common\Connect-Service.ps1'
    if (-not (Test-Path -Path $connectServicePath)) {
        Write-Error "Connect-Service.ps1 not found at '$connectServicePath'."
        return
    }
}

# Connect-RequiredService -- extracted to Orchestrator/Connect-RequiredService.ps1

# ------------------------------------------------------------------
# Run collectors
# ------------------------------------------------------------------
$script:runDnsAuthentication = $false
$summaryResults = [System.Collections.Generic.List[PSCustomObject]]::new()
$issues = [System.Collections.Generic.List[PSCustomObject]]::new()
# Collectors whose workload the tenant is not licensed for (#1246). Kept out of
# the summary's Error column, which marks a collector as incomplete.
$notLicensedCollectors = [System.Collections.Generic.List[string]]::new()
$overallStart = Get-Date


# Blocked scripts check -- extracted to Orchestrator/Test-BlockedScripts.ps1
if (-not (Test-BlockedScripts -ProjectRoot $projectRoot -NonInteractive:($NonInteractive -or $PreflightOnly))) { return }

# Initialize real-time security check progress display
$progressHelper = Join-Path -Path $projectRoot -ChildPath 'Common\Show-CheckProgress.ps1'
if (-not $PreflightOnly -and (Test-Path -Path $progressHelper)) {
    . $progressHelper
    $registryHelper = Join-Path -Path $projectRoot -ChildPath 'Common\Import-ControlRegistry.ps1'
    if (Test-Path -Path $registryHelper) {
        . $registryHelper
        $controlsDir = Join-Path -Path $projectRoot -ChildPath 'controls'
        $progressRegistry = Import-ControlRegistry -ControlsPath $controlsDir
        # Exposed globally so dot-sourced collectors can resolve registry.remediation as fallback
        $global:M365AssessRegistry = $progressRegistry
        if ($progressRegistry.Count -gt 1) {
            # When connections are active, initialize progress silently --
            # the console summary is deferred until Connect-RequiredService
            # resolves tenant licenses after the first Graph connection.
            # When connections are skipped, print immediately (no licenses to resolve).
            $progressParams = @{
                ControlRegistry = $progressRegistry
                ActiveSections  = $Section
            }
            if (-not $SkipConnection) { $progressParams['Silent'] = $true }
            if ($QuickScan) { $progressParams['SeverityFilter'] = @('Critical', 'High') }
            Initialize-CheckProgress @progressParams
        }
    } else {
        Write-Warning "Import-ControlRegistry.ps1 not found - progress tracking disabled."
    }
} elseif (-not $PreflightOnly) {
    Write-Warning "Show-CheckProgress.ps1 not found - progress display disabled."
}

# Load cross-platform DNS resolver (Resolve-DnsName on Windows, dig on macOS/Linux)
$dnsHelper = Join-Path -Path $projectRoot -ChildPath 'Common\Resolve-DnsRecord.ps1'
if (Test-Path -Path $dnsHelper) { . $dnsHelper }

# Optimize section execution order to minimize service reconnections.
# Group all EXO-dependent sections before Purview-dependent sections so
# that running both Inventory and Security avoids EXO→Purview→EXO thrashing.
$sectionOrder = @(
    'Tenant', 'Identity', 'Licensing', 'Email', 'Intune',
    'Inventory',        # EXO-dependent — run before Security's Purview collectors
    'Compromise',       # Opt-in hunt: EXO (mailbox rules) + Graph (directory audit)
    'Security',         # Graph → EXO (Defender) → Purview (DLP/Compliance)
    'Collaboration', 'PowerBI', 'PowerPlatform', 'Hybrid',
    'ActiveDirectory', 'SOC2',
    'ValueOpportunity'  # Must run last — reads adoption signals from all other sections
)
$Section = $sectionOrder | Where-Object { $_ -in $Section }

# ------------------------------------------------------------------
# DryRun — preview, then exit
# ------------------------------------------------------------------
if ($DryRun) {
    $gateNotApplicable = $true
    Write-Host ''
    Write-Host '  ── Dry Run Preview ──' -ForegroundColor Cyan
    Write-Host ''
    Write-Host "  Tenant:       $TenantId" -ForegroundColor White
    Write-Host "  Environment:  $M365Environment" -ForegroundColor White
    Write-Host "  Version:      v$script:AssessmentVersion" -ForegroundColor White
    Write-Host "  Output:       $assessmentFolder" -ForegroundColor White
    if ($QuickScan) { Write-Host '  Mode:         QuickScan (Critical + High only)' -ForegroundColor Yellow }
    if ($Comprehensive) {
        $outputs = @(
            if ($AutoBaseline) { 'baseline and drift' }
            if ($IncludeTrend) { 'trend' }
            if ($EvidencePackage) { 'evidence package' }
            if ($OscalFramework) { "OSCAL ($($OscalFramework -join ', '))" }
        )
        Write-Host '  Mode:         Comprehensive' -ForegroundColor Yellow
        Write-Host "  Also writes:  $($outputs -join ', ')" -ForegroundColor White
        foreach ($item in $comprehensivePlan.LeftOut) { Write-Host "  Left out:     $item" -ForegroundColor DarkGray }
    }
    Write-Host ''

    # Sections and their services
    Write-Host '  Sections:' -ForegroundColor Cyan
    foreach ($s in $Section) {
        $services = if ($sectionServiceMap.ContainsKey($s) -and $sectionServiceMap[$s].Count -gt 0) { $sectionServiceMap[$s] -join ', ' } else { '(none)' }
        $collectorCount = if ($collectorMap.Contains($s)) { $collectorMap[$s].Count } else { 0 }
        $collectorNoun = if ($collectorCount -eq 1) { 'collector' } else { 'collectors' }
        Write-Host "    $([char]0x25B8) $s — $collectorCount $collectorNoun — services: $services" -ForegroundColor DarkGray
    }
    Write-Host ''

    # Graph scopes
    if ($graphScopes -and $graphScopes.Count -gt 0) {
        Write-Host "  Graph scopes ($($graphScopes.Count)):" -ForegroundColor Cyan
        foreach ($scope in ($graphScopes | Sort-Object)) {
            Write-Host "    $scope" -ForegroundColor DarkGray
        }
        Write-Host ''
    }

    # Check counts from progress state
    if ($global:CheckProgressState) {
        $totalChecks = $global:CheckProgressState.Total
        $collectorCounts = $global:CheckProgressState.CollectorCounts
        $labelMap = $global:CheckProgressState.LabelMap
        $checkNoun = if ($totalChecks -eq 1) { 'check' } else { 'checks' }
        Write-Host "  Security checks: $totalChecks $checkNoun queued" -ForegroundColor Cyan
        if ($collectorCounts) {
            # Sort by count descending for quick visual scan
            $sorted = $collectorCounts.GetEnumerator() | Sort-Object -Property Value -Descending
            foreach ($entry in $sorted) {
                $label = if ($labelMap -and $labelMap.ContainsKey($entry.Key)) { $labelMap[$entry.Key] } else { $entry.Key }
                Write-Host "    $([char]0x25B8) $label — $($entry.Value) checks" -ForegroundColor DarkGray
            }
        }
        Write-Host ''
    }

    Write-Host '  No connections made. No data collected.' -ForegroundColor DarkGray
    Write-Host '  Remove -DryRun to run the assessment.' -ForegroundColor DarkGray
    Write-Host ''

    # Clean up the empty output folder created earlier
    if (Test-Path -Path $assessmentFolder) {
        Remove-Item -Path $assessmentFolder -Recurse -Force -ErrorAction SilentlyContinue
    }
    return
}

$accessAuthMode = if ($ManagedIdentity -or ($ClientId -and ($CertificateThumbprint -or $Certificate -or $CertificatePath -or $ClientSecret))) { 'AppOnly' } else { 'Delegated' }
if ($PreflightOnly) {
    Write-Host '  Access preflight only. No assessment collectors will run.' -ForegroundColor Cyan
    $requested = @($Section | ForEach-Object { $sectionServiceMap[$_] } | Sort-Object -Unique)
    $manual = @($Section | Where-Object { -not $sectionServiceMap[$_].Count })
    # Graph first for authentication. EXO and Purview replace one another,
    # so record their outcomes before disconnecting and never reconnect here.
    try {
        foreach ($service in 'Graph', 'ExchangeOnline', 'Purview', 'Teams') {
            if ($service -notin $requested) { continue }
            Connect-RequiredService -Services @($service) -SectionName 'Setup'
            $assessmentFolder = $script:assessmentFolder
        }
        Update-PermissionDeficitsAccess -OutputFolder $assessmentFolder -ActiveSections $Section `
            -SectionServiceMap $sectionServiceMap -ServiceSignIns $serviceSignIns -AuthMode $accessAuthMode `
            -DirectoryRoles $script:assessmentDirectoryRoles -WorkloadAccess $workloadAccess -SkipPurview:$SkipPurview
        $path = Join-Path $assessmentFolder '_PermissionDeficits.json'
        $access = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
        $affected = @($Section | Where-Object { $_ -notin $manual -and $access.sections[$_].ok -ne $true })
        # NotLicensed suppresses retries but is not an access failure.
        $status = if ($affected.Count -or $issues.Count) { 'NeedsAttention' }
            elseif ($manual.Count) { 'ManualReview' } else { 'Verified' }
        foreach ($entry in $serviceSignIns.GetEnumerator()) {
            $commands = $workloadAccess[$entry.Key]
            $suffix = if ($commands) { " (commands: $($commands.status))" } else { '' }
            Write-Host "    $($entry.Key): $($entry.Value)$suffix"
        }
        if ($manual.Count) { Write-Host "    Verify separately: $($manual -join ', ')." -ForegroundColor Yellow }
        if ($affected.Count) { Write-Host "    Check access for: $($affected -join ', ')." -ForegroundColor Yellow }
        if ($issues.Count) {
            Export-IssueReport -Path (Join-Path $assessmentFolder '_Assessment-Issues.log') -Issues @($issues) `
                -TenantName $TenantId -OutputPath $assessmentFolder -Version $script:AssessmentVersion
            foreach ($issue in $issues) { Write-Host "    $($issue.Description) - $($issue.Action)" -ForegroundColor Yellow }
        }
        $message = "Preflight: $status. Results: $path"
        Write-Host "  $message" -ForegroundColor $(if ($status -eq 'Verified') { 'Green' } else { 'Yellow' })
        Write-AssessmentLog -Level INFO -Message $message -Section Setup
        return [PSCustomObject]@{
            Status = $status; Sections = @($Section); AffectedSections = $affected; ManualReview = $manual
            Services = $access.services; Issues = @($issues); OutputFolder = $assessmentFolder; PermissionsPath = $path
        }
    }
    finally {
        Disconnect-AssessmentService -Services @($connectedServices)
    }
}

if ($Comprehensive) {
    Write-AssessmentLog -Level INFO -Message "Comprehensive run. Turned on: $($comprehensivePlan.Settings.Keys -join ', ')"
    foreach ($item in $comprehensivePlan.LeftOut) {
        Write-Host "  Not included: $item" -ForegroundColor DarkGray
        Write-AssessmentLog -Level INFO -Message "Comprehensive run left out: $item"
    }
}

if ($reviewEnabled -and $SkipConnection) {
    try {
        $reviewTenant = Resolve-SharePointReviewTenant -TenantId $TenantId
        $script:resolvedTenantId = $reviewTenant
    }
    catch {
        & $skipSharePointReview $_.Exception.Message
        $reviewEnabled = $collectReviewEvidence = $SharePointReview = $false
    }
}

# Parameters for one collector. Shared by the collector loop and the parallel
# plan, so a worker gets exactly what a sequential run would pass.
$getCollectorParams = {
    param([hashtable]$collector, [string]$sectionName)
    $collectorParams = @{}
    if ($collector.ContainsKey('Params')) {
        $collectorParams = $collector.Params.Clone()
    }

    if ($SharePointReview -and $collector.Name -eq '31-SharePoint-Inventory') {
        # Keep Graph's download progress out of the assessment display.
        $collectorParams.ProgressAction = 'SilentlyContinue'
        if ('Inventory' -notin $Section) { $collectorParams.SkipDriveLookup = $true }
        if ($discoverSelection) { $collectorParams.DiscoverSites = $true }
        if ($SharePointInspectAll) { $collectorParams.MaxPages = 1000 }
    }

    # Reuse audit evidence collected before the Exchange-to-Purview transition.
    if ($collector.Name -in '19b-Compliance-Security-Config', '33-SOC2-Security-Controls' -and $assessmentEvidence.ContainsKey('ExchangeAudit')) {
        $collectorParams['AuditConfigEvidence'] = $assessmentEvidence.ExchangeAudit
    }

    # Compromise collectors read directory audit history for the requested window.
    if ($sectionName -eq 'Compromise') {
        $collectorParams['LookbackDays'] = $CompromiseLookbackDays
    }

    # Value Opportunity collectors need project root + assessment folder paths
    if ($collector.ContainsKey('PassProjectContext') -and $collector.PassProjectContext) {
        $collectorParams['ProjectRoot'] = $projectRoot
        $collectorParams['AssessmentFolder'] = $assessmentFolder
    }

    if ($collector.Name -eq '41-Feature-Adoption') {
        $collected = @($summaryResults | Where-Object { $_.Status -in 'Complete', 'Partial' -and $_.FileName })
        $collectorParams['SignalFiles'] = @($collected | Where-Object Items -gt 0 | ForEach-Object FileName)
        $collectorParams['PartialFiles'] = @($collected | Where-Object Status -eq 'Partial' | ForEach-Object FileName)
        # A complete read that found nothing is an answer. A workload that is not licensed gives none.
        $collectorParams['EmptyFiles'] = @($collected | Where-Object {
            $_.Status -eq 'Complete' -and $_.Items -eq 0 -and -not $notLicensedCollectors.Contains($_.Collector)
        } | ForEach-Object FileName)
    }

    # Collectors that get their own token for a non-Graph API (#1095)
    if ($collector.ContainsKey('PassAuthContext') -and $collector.PassAuthContext) {
        if ($TenantId)              { $collectorParams['TenantId'] = $TenantId }
        if ($ClientId)              { $collectorParams['ClientId'] = $ClientId }
        if ($CertificateThumbprint) { $collectorParams['CertificateThumbprint'] = $CertificateThumbprint }
        if ($ClientSecret)          { $collectorParams['ClientSecret'] = $ClientSecret }
        if ($M365Environment)       { $collectorParams['M365Environment'] = $M365Environment }
    }

    # Collectors with a second output file
    if ($collector.ContainsKey('HasSecondary') -and $collector.HasSecondary) {
        $secondaryCsvPath = Join-Path -Path $assessmentFolder -ChildPath "$($collector.SecondaryName).csv"
        $collectorParams[$collector.SecondaryParameter] = $secondaryCsvPath
    }
    return $collectorParams
}

# Parameters for the SharePoint review, shared by the parallel start and the review step.
$getReviewParams = {
    param([string]$Tenant)
    @{
        AssessmentFolder = $assessmentFolder
        TenantId = $Tenant
        ReportPath = $SharePointReportPath
        SiteId = $SharePointSiteId
        SiteUrl = $SharePointSiteUrl
        SelectSites = [bool]$SharePointSelectSites
        InspectSites = $SharePointInspectSites
        InspectAll = [bool]$SharePointInspectAll
        BatchSize = $SharePointBatchSize
        BaselineRoot = if ($automaticReview -and $AutoBaseline) { Join-Path $OutputFolder 'Baselines' }
        LibraryId = $SharePointLibraryId
        IncludeFiles = [bool]$SharePointIncludeFiles
        SkipInherited = [bool]$SharePointSkipInherited
        ResolveAccess = [bool]$SharePointResolveAccess
        ReadSitePolicy = [bool]$SharePointReadSitePolicy
        MaxItems = $SharePointMaxItems
        MaxRequests = $SharePointMaxRequests
        MaxSeconds = $SharePointMaxSeconds
    }
}

# ------------------------------------------------------------------
# App registration runs: start parallel workers. They need no sign-in prompt,
# so several sessions can collect at once. Everything below still runs in
# section order; see Orchestrator/ParallelCollection.ps1.
# ------------------------------------------------------------------
$canRunParallel = $ClientId -and ($CertificateThumbprint -or $CertificatePath -or $ClientSecret) -and -not $SkipConnection
if ($canRunParallel -and -not $Sequential) {
    $planArgs = @{ Section = $Section; CollectorMap = $collectorMap; SectionServiceMap = $sectionServiceMap; SkipPurview = $SkipPurview }
    $plan = @(Get-ParallelCollectorPlan @planArgs)
    if ((Get-ParallelWorkerCount -Plan $plan).Values -gt 0) {
        # Sign in here first: the workers need the same access, and the licenses
        # decide which collectors run at all.
        $graphSection = $Section | Where-Object { $_ -in $plan.Section } | Select-Object -First 1
        Connect-RequiredService -Services @('Graph') -SectionName $graphSection
        $assessmentFolder = $script:assessmentFolder
        $exchangeSections = @($plan | Where-Object { $_.Service -eq 'ExchangeOnline' -and -not $_.Collector.ParallelService }).Section
        if ($exchangeSections -and $plan.Service -contains 'Purview' -and $connectedServices.Contains('Graph')) {
            # The Purview collectors score audit evidence that only Exchange holds.
            $exchangeSection = $Section | Where-Object { $_ -in $exchangeSections } | Select-Object -First 1
            Connect-RequiredService -Services @('ExchangeOnline') -SectionName $exchangeSection
            $assessmentFolder = $script:assessmentFolder
            if ($connectedServices.Contains('ExchangeOnline')) { Save-ExchangeAuditEvidence -SectionName $exchangeSection }
        }

        if ($connectedServices.Contains('Graph')) {
            $plan = @(Get-ParallelCollectorPlan @planArgs -TenantLicenses $script:tenantLicenses -FailedServices @($failedServices))
            foreach ($job in $plan) {
                $job | Add-Member -NotePropertyName Parameters -NotePropertyValue (& $getCollectorParams $job.Collector $job.Section)
            }
            $workerCount = Get-ParallelWorkerCount -Plan $plan
            if ($workerCount.Values -gt 0 -and $collectReviewEvidence) {
                try {
                    $earlyTenant = Resolve-SharePointReviewTenant -TenantId $(if ($reviewTenant) { $reviewTenant } else { $TenantId })
                    $reviewJob = New-ParallelReviewJob -Plan $plan -Parameter (& $getReviewParams $earlyTenant)
                    if ($reviewJob) {
                        # The review waits for these, so they go first.
                        $plan = @(@($plan | Where-Object { $_.Name -in $reviewJob.WaitFor }) + @($plan | Where-Object { $_.Name -notin $reviewJob.WaitFor }) + $reviewJob)
                        $workerCount.SharePointReview = 1
                    }
                }
                catch { Write-AssessmentLog -Level INFO -Message "The SharePoint review runs after the other collectors. $($_.Exception.Message)" }
            }
            $workerConnection = @{ TenantId = $TenantId; ClientId = $ClientId; M365Environment = $M365Environment }
            if ($CertificateThumbprint) { $workerConnection.CertificateThumbprint = $CertificateThumbprint }
            if ($CertificatePath) { $workerConnection.CertificatePath = (Resolve-Path -LiteralPath $CertificatePath).ProviderPath }
            if ($CertificatePassword) { $workerConnection.CertificatePassword = $CertificatePassword }
            if ($ClientSecret) { $workerConnection.ClientSecret = $ClientSecret }
            if ($workerCount.Values -gt 0) {
                try {
                    $parallel = Start-ParallelCollection -Plan $plan -WorkerCount $workerCount -ProjectRoot $projectRoot -Connection $workerConnection -SectionModuleMap $sectionModuleMap
                    $sessions = @($workerCount.GetEnumerator() | Where-Object { $_.Value } | ForEach-Object { "$($_.Key) $($_.Value)" }) -join ', '
                    Write-Host "    Collecting in parallel with $($parallel.Workers.Count) extra sessions ($sessions)" -ForegroundColor Gray
                    # Collectors finish out of order, so show milestones, not every one.
                    $script:Milestones = @{ Start = Get-Date; Position = 0; Total = @($Section).Count }
                    if ($global:CheckProgressState) { $global:CheckProgressState.Quiet = $true }
                    if ($workerCount.SharePointReview) { Show-Milestone -Text 'The SharePoint review will run in the background once its site list is ready' }
                    Write-AssessmentLog -Level INFO -Message "Parallel collection: $($plan.Count) collectors, $($parallel.Workers.Count) extra sessions ($sessions). Use -Sequential to turn this off."
                }
                catch {
                    $parallel = $null
                    Write-AssessmentLog -Level WARN -Message "Parallel collection could not start. Collecting one at a time. $($_.Exception.Message)"
                }
            }
        }
    }
}

foreach ($sectionName in $Section) {
    # Finish the deferred email checks before the final section scores adoption.
    if ($sectionName -eq 'ValueOpportunity' -and $script:runDnsAuthentication) {
        Invoke-DnsAuthentication -AssessmentFolder $assessmentFolder -ProjectRoot $projectRoot -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
        $script:runDnsAuthentication = $false
    }
    if (-not $collectorMap.Contains($sectionName)) {
        Write-AssessmentLog -Level WARN -Message "Unknown section '$sectionName' — skipping."
        continue
    }

    $collectors = $collectorMap[$sectionName]

    # Skip Purview collectors (and their Security and Compliance connection overhead) when -SkipPurview is set
    if ($SkipPurview) {
        $purviewCollectors = @($collectors | Where-Object { $_.ContainsKey('RequiredServices') -and $_.RequiredServices -contains 'Purview' })
        if ($purviewCollectors.Count -gt 0) {
            $collectors = @($collectors | Where-Object { -not ($_.ContainsKey('RequiredServices') -and $_.RequiredServices -contains 'Purview') })
            foreach ($skipped in $purviewCollectors) {
                Write-AssessmentLog -Level INFO -Message "Skipped: $($skipped.Label) (-SkipPurview)" -Section $sectionName -Collector $skipped.Label
            }
        }
    }

    Show-SectionHeader -Name $sectionName

    # For sections that require Graph, verify the token is still valid before
    # running collectors. Device code tokens expire mid-run for long assessments.
    # Only check if Graph was already connected in a prior section — on the first
    # Graph section the token cannot have expired yet (Connect-RequiredService runs below).
    if (-not $SkipConnection -and $sectionServiceMap[$sectionName] -contains 'Graph' -and $connectedServices.Contains('Graph')) {
        if (-not (Test-GraphTokenValid)) {
            Write-Warning "Graph token is no longer valid before starting $sectionName. Skipping section — re-run with Interactive or Certificate auth."
            foreach ($collector in $collectors) {
                $summaryResults.Add([PSCustomObject]@{
                    Section   = $sectionName
                    Collector = $collector.Label
                    FileName  = "$($collector.Name).csv"
                    Status    = 'Skipped'
                    Items     = 0
                    Duration  = '00:00'
                    Error     = 'Graph token expired'
                })
                Show-CollectorResult -Label $collector.Label -Status 'Skipped' -Items 0 -DurationSeconds 0 -ErrorMessage 'Graph token expired'
                Write-AssessmentLog -Level WARN -Message "Skipped: $($collector.Label) — Graph token expired" -Section $sectionName -Collector $collector.Label
            }
            continue
        }
    }

    # Connect to services: use per-collector RequiredServices if defined,
    # otherwise connect all section-level services up front.
    # If the section is MIXED (some collectors have RequiredServices, others do not),
    # connect section-level services upfront so un-annotated collectors are never
    # dispatched without a connection. Per-collector Connect-RequiredService calls
    # below are idempotent and will no-op if already connected.
    $hasPerCollectorRequirements = ($collectors | Where-Object { $_.ContainsKey('RequiredServices') }).Count -gt 0
    $hasMixedRequirements        = $hasPerCollectorRequirements -and ($collectors | Where-Object { -not $_.ContainsKey('RequiredServices') }).Count -gt 0
    if (-not $SkipConnection -and (-not $hasPerCollectorRequirements -or $hasMixedRequirements)) {
        $sectionServices = $sectionServiceMap[$sectionName]
        Connect-RequiredService -Services $sectionServices -SectionName $sectionName
        $assessmentFolder = $script:assessmentFolder
    }

    # Check if ALL section services failed — skip entire section if so
    $sectionServices = $sectionServiceMap[$sectionName]
    $unavailableServices = @($sectionServices | Where-Object { $failedServices.Contains($_) })
    $allSectionServicesFailed = ($unavailableServices.Count -eq $sectionServices.Count -and $sectionServices.Count -gt 0 -and -not $SkipConnection)

    if ($allSectionServicesFailed) {
        $skipReason = "$($unavailableServices -join ', ') not connected"
        foreach ($collector in $collectors) {
            $summaryResults.Add([PSCustomObject]@{
                Section   = $sectionName
                Collector = $collector.Label
                FileName  = "$($collector.Name).csv"
                Status    = 'Skipped'
                Items     = 0
                Duration  = '00:00'
                Error     = $skipReason
            })
            Show-CollectorResult -Label $collector.Label -Status 'Skipped' -Items 0 -DurationSeconds 0 -ErrorMessage $skipReason
            Write-AssessmentLog -Level WARN -Message "Skipped: $($collector.Label) — $skipReason" -Section $sectionName -Collector $collector.Label
        }

        # DNS lookups need no Exchange connection: still run them from the Graph
        # verified domains so a scan without Exchange keeps SPF, DMARC and MTA-STS.
        if ($sectionName -eq 'Email') {
            $script:runDnsAuthentication = $true
            Write-AssessmentLog -Level INFO -Message "Exchange Online unavailable; DNS checks will use the Graph verified domains" -Section 'Email' -Collector $dnsCollector.Label
        }
        continue
    }

    # Import Graph submodules required by this section's collectors
    if ($sectionModuleMap.ContainsKey($sectionName)) {
        foreach ($mod in $sectionModuleMap[$sectionName]) {
            Import-Module -Name $mod -ErrorAction SilentlyContinue
        }
    }

    foreach ($collector in $collectors) {
        # Collectors that share a script declare the checks each run owns, so a
        # backfill never duplicates checks another run of the script scored.
        $collectorCheckIds = @(if ($collector.ContainsKey('CheckIds')) { $collector.CheckIds })

        # Per-collector service requirement: connect just-in-time, then check
        if ($collector.ContainsKey('RequiredServices') -and -not $SkipConnection) {
            Connect-RequiredService -Services $collector.RequiredServices -SectionName $sectionName
            $assessmentFolder = $script:assessmentFolder

            $collectorUnavailable = @($collector.RequiredServices | Where-Object { $failedServices.Contains($_) })
            if ($collectorUnavailable.Count -gt 0) {
                $skipReason = "$($collectorUnavailable -join ', ') not connected"
                # The checks this collector owns are reported as not evaluated
                # rather than left out of the report (#1049).
                $notEvaluatedParams = @{
                    ScriptPath = (Join-Path -Path $projectRoot -ChildPath $collector.Script)
                    CsvPath    = (Join-Path -Path $assessmentFolder -ChildPath "$($collector.Name).csv")
                    Reason     = $skipReason
                    Label      = $collector.Label
                    CheckId    = $collectorCheckIds
                }
                $skippedItems = Write-NotEvaluatedCsv @notEvaluatedParams
                $summaryResults.Add([PSCustomObject]@{
                    Section   = $sectionName
                    Collector = $collector.Label
                    FileName  = "$($collector.Name).csv"
                    Status    = 'Skipped'
                    Items     = $skippedItems
                    Duration  = '00:00'
                    Error     = $skipReason
                })
                Show-CollectorResult -Label $collector.Label -Status 'Skipped' -Items 0 -DurationSeconds 0 -ErrorMessage $skipReason
                Write-AssessmentLog -Level WARN -Message "Skipped: $($collector.Label) — $skipReason" -Section $sectionName -Collector $collector.Label
                continue
            }
        }

        if ($reviewEnabled -and $collector.Name -in @('20-SharePoint-OneDrive','20b-SharePoint-Security-Config','31-SharePoint-Inventory') -and
            ($SkipConnection -or $connectedServices.Contains('Graph'))) {
            $expectedTenant = if ($reviewTenant) { $reviewTenant } else { $TenantId }
            try {
                $reviewTenant = Resolve-SharePointReviewTenant -TenantId $expectedTenant
                $script:resolvedTenantId = $reviewTenant
            }
            catch {
                & $skipSharePointReview $_.Exception.Message
                $reviewEnabled = $collectReviewEvidence = $SharePointReview = $false
            }
        }

        $collectorStart = Get-Date
        $scriptPath = Join-Path -Path $projectRoot -ChildPath $collector.Script
        $csvPath = Join-Path -Path $assessmentFolder -ChildPath "$($collector.Name).csv"
        $status = 'Failed'
        $itemCount = 0
        $errorMessage = ''
        $parallelOutput = $null

        # A workload with no active service plan is not run: its checks are
        # NotLicensed and the collector is Complete, with no issue entry (#1246).
        $unlicensedWorkload = Get-UnlicensedWorkload -Collector $collector -TenantLicenses $script:tenantLicenses
        if ($unlicensedWorkload) {
            $notLicensedReason = "Not licensed: no active $unlicensedWorkload service plan in this tenant"
            $notLicensedParams = @{
                ScriptPath = $scriptPath
                CsvPath    = $csvPath
                Reason     = "Request not applicable to target tenant ($notLicensedReason)"
                Label      = $collector.Label
                CheckId    = $collectorCheckIds
            }
            $notLicensedItems = Write-NotEvaluatedCsv @notLicensedParams
            $summaryResults.Add([PSCustomObject]@{
                Section   = $sectionName
                Collector = $collector.Label
                FileName  = "$($collector.Name).csv"
                Status    = 'Complete'
                Items     = $notLicensedItems
                Duration  = '00:00'
                Error     = ''
            })
            $notLicensedCollectors.Add($collector.Label)
            Show-CollectorResult -Label $collector.Label -Status 'Complete' -Items $notLicensedItems -DurationSeconds 0 -ErrorMessage $notLicensedReason
            Write-AssessmentLog -Level INFO -Message "$($collector.Label): $notLicensedReason; checks reported as not licensed" -Section $sectionName -Collector $collector.Label
            continue
        }

        Write-AssessmentLog -Level INFO -Message "Running: $($collector.Label)" -Section $sectionName -Collector $collector.Label
        if (Get-Command -Name Update-ProgressStatus -ErrorAction SilentlyContinue) {
            Update-ProgressStatus -Message "Running $($collector.Label)..."
        }

        try {
            if (-not (Test-Path -Path $scriptPath)) {
                throw "Script not found: $scriptPath"
            }

            $collectorParams = & $getCollectorParams $collector $sectionName

            # Child-process collectors (e.g., PowerBI) run in an isolated pwsh
            # process to avoid .NET assembly version conflicts.  The PowerBI module
            # ships Microsoft.Identity.Client 4.64 while Microsoft.Graph loads 4.78;
            # a child process gets its own AppDomain and avoids the clash.
            if ($collector.ContainsKey('IsChildProcess') -and $collector.IsChildProcess) {
                # MicrosoftPowerBIMgmt device code auth hangs on Linux/macOS.
                # Service principal auth works cross-platform; interactive auth requires Windows.
                $hasSp = $ClientId -and ($CertificateThumbprint -or $ClientSecret)
                if (-not $IsWindows -and -not $hasSp) {
                    $skipMsg = 'Power BI collector skipped: MicrosoftPowerBIMgmt interactive auth is not supported on non-Windows platforms. Re-run on Windows, or supply -ClientId with -ClientSecret / -CertificateThumbprint to use service principal auth.'
                    Write-Warning $skipMsg
                    Write-AssessmentLog -Level WARN -Message $skipMsg -Section $sectionName -Collector $collector.Label
                    $summaryResults.Add([PSCustomObject]@{
                        Section   = $sectionName
                        Collector = $collector.Label
                        FileName  = "$($collector.Name).csv"
                        Status    = 'Skipped'
                        Items     = 0
                        Duration  = '00:00'
                        Error     = 'Platform not supported for interactive auth'
                    })
                    Show-CollectorResult -Label $collector.Label -Status 'Skipped' -Items 0 -DurationSeconds 0 -ErrorMessage 'Platform not supported for interactive auth'
                    continue
                }
                Write-Host "    Connecting to Power BI..." -ForegroundColor Yellow
                Write-Host "    Running in isolated process (assembly compatibility)..." -ForegroundColor Gray
                Write-AssessmentLog -Level INFO -Message "Running $($collector.Label) in child process to avoid MSAL assembly conflict" -Section $sectionName -Collector $collector.Label
                $childCsvPath = $csvPath
                # Build a self-contained script that connects + runs the collector.
                # It is written to a temp file, so it must never hold a credential.
                $childLaunchParams = @{
                    ConnectServicePath    = $connectServicePath
                    CollectorPath         = $scriptPath
                    OutputCsvPath         = $childCsvPath
                    IsWindowsPlatform     = $IsWindows
                    TenantId              = $TenantId
                    M365Environment       = $M365Environment
                    ClientId              = $ClientId
                    CertificateThumbprint = $CertificateThumbprint
                    UseDeviceCode         = $UseDeviceCode
                }
                if ($ClientSecret) { $childLaunchParams.ClientSecret = $ClientSecret }
                $childLaunch = New-PowerBIChildLaunch @childLaunchParams
                if (-not $UseDeviceCode -and -not $IsWindows -and -not ($ClientId -and ($CertificateThumbprint -or $ClientSecret))) {
                    Write-Host "    Using device code auth (interactive browser not supported on this platform)" -ForegroundColor Yellow
                }

                $childScriptFile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "m365assess_pbi_$([System.IO.Path]::GetRandomFileName()).ps1"
                $childOutputFile = [System.IO.Path]::ChangeExtension($childScriptFile, '.log')
                $childErrFile    = [System.IO.Path]::ChangeExtension($childScriptFile, '.err')
                Set-Content -Path $childScriptFile -Value $childLaunch.ScriptText -Encoding UTF8
                $childTimeoutSec = if ($UseDeviceCode -or (-not $IsWindows -and -not ($ClientId -and ($CertificateThumbprint -or $ClientSecret)))) { 120 } else { 90 }
                $childNeedsConsole = $UseDeviceCode -or (-not $IsWindows -and -not ($ClientId -and ($CertificateThumbprint -or $ClientSecret)))
                $childStartParams = @{
                    FilePath     = 'pwsh'
                    ArgumentList = '-NoProfile', '-File', $childScriptFile
                    Environment  = $childLaunch.Environment
                    NoNewWindow  = $true
                    PassThru     = $true
                }
                try {
                    if ($childNeedsConsole) {
                        # Device code auth: don't redirect output so the user sees the
                        # login prompt. Use a background job with timeout instead.
                        $childProc = Start-Process @childStartParams
                    }
                    else {
                        # Service principal / Windows interactive: redirect output for
                        # clean console and capture errors.
                        $childProc = Start-Process @childStartParams -RedirectStandardOutput $childOutputFile -RedirectStandardError $childErrFile
                    }

                    $exited = $childProc.WaitForExit($childTimeoutSec * 1000)

                    if (-not $exited) {
                        $childProc.Kill()
                        $childProc.WaitForExit(5000)
                        throw "Child process timed out after ${childTimeoutSec}s — Power BI connection or API is unresponsive. Verify the account has Power BI Service Administrator role. The assessment will continue without Power BI data."
                    }

                    # Read captured output for warnings/errors (only when redirected)
                    if (-not $childNeedsConsole) {
                        $childStderrContent = if (Test-Path $childErrFile) { Get-Content -Path $childErrFile -Raw } else { '' }
                        if ($childStderrContent) {
                            Write-AssessmentLog -Level WARN -Message "Child process stderr: $($childStderrContent.Trim())" -Section $sectionName -Collector $collector.Label
                        }
                    }

                    if ($childProc.ExitCode -ne 0) {
                        $errDetail = if (-not $childNeedsConsole -and (Test-Path $childErrFile)) { (Get-Content -Path $childErrFile -Raw).Trim() } else { "Exit code $($childProc.ExitCode)" }
                        throw "Child process failed: $errDetail"
                    }

                    if (Test-Path -Path $childCsvPath) {
                        $results = @(Import-Csv -Path $childCsvPath)
                        $itemCount = $results.Count
                        # Unknown rows (evidence gaps) make a child-process collector
                        # Partial too, with an issue entry (#1238, #1239)
                        $childUnknown = @($results | Where-Object { $_.PSObject.Properties['Status'] -and $_.Status -eq 'Unknown' })
                        $status = if ($childUnknown.Count) { 'Partial' } else { 'Complete' }
                        $partialIssue = Get-PartialCollectorIssue -Status $status -Results $results -Section $sectionName -Collector $collector.Label
                        if ($partialIssue) {
                            $issues.Add($partialIssue)
                            $errorMessage = $partialIssue.Description
                            Write-AssessmentLog -Level WARN -Message $partialIssue.Description -Section $sectionName -Collector $collector.Label
                        }
                    }
                    else {
                        throw "Child process completed but CSV output not found at $childCsvPath"
                    }
                }
                finally {
                    Remove-Item -Path $childScriptFile -ErrorAction SilentlyContinue
                    Remove-Item -Path $childOutputFile -ErrorAction SilentlyContinue
                    Remove-Item -Path $childErrFile -ErrorAction SilentlyContinue
                }

                # Skip normal in-process execution
                $collectorDuration = ((Get-Date) - $collectorStart).TotalSeconds
                Show-CollectorResult -Label $collector.Label -Status $status -Items $itemCount -DurationSeconds $collectorDuration -ErrorMessage $errorMessage
                $summaryResults.Add([PSCustomObject]@{
                    Section   = $sectionName
                    Collector = $collector.Label
                    FileName  = "$($collector.Name).csv"
                    Status    = $status
                    Items     = $itemCount
                    Duration  = Format-ElapsedTime -Duration ([timespan]::FromSeconds($collectorDuration))
                    Error     = $errorMessage
                })
                Write-AssessmentLog -Level INFO -Message "Completed: $($collector.Label) -- $status, $itemCount items, $([math]::Round($collectorDuration, 1))s" -Section $sectionName -Collector $collector.Label
                continue
            }

            # Capture warnings (3>&1) so they go to log instead of console.
            # Suppress error stream (2>$null) to prevent Graph SDK cmdlets from
            # dumping raw API errors to console; terminating errors still propagate
            # to the catch block below via the exception mechanism.
            if ($parallel) {
                $parallelOutput = Receive-ParallelCollectorOutput -State $parallel -Name $collector.Name -Label $collector.Label -Parameter $collectorParams
            }
            if ($parallelOutput) {
                if (Get-Command -Name Update-CheckProgress -ErrorAction SilentlyContinue) {
                    foreach ($check in $parallelOutput.Checks) { Update-CheckProgress -CheckId $check.CheckId -Setting $check.Setting -Status $check.Status }
                }
                if ($parallelOutput.Failure) { throw [System.InvalidOperationException]::new($parallelOutput.Failure.Message) }
                $capturedWarnings = @($parallelOutput.Warnings)
                $results = @($parallelOutput.Rows)
            }
            else {
                # Time spent waiting for a worker is not collection time.
                $collectorStart = Get-Date
                $rawOutput = & $scriptPath @collectorParams 3>&1 2>$null
                $capturedWarnings = @($rawOutput | Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
                $results = @($rawOutput | Where-Object { $null -ne $_ -and $_ -isnot [System.Management.Automation.WarningRecord] })
            }

            # Log collection failures consistently, including non-permission HTTP errors.
            $hasPermissionWarning = $false
            $collectorIssues = [System.Collections.Generic.List[object]]::new()
            $notProvisionedSeen = $false
            foreach ($w in $capturedWarnings) {
                # The service is not provisioned: a licensing result, not a failure (#1246)
                if (Test-NotProvisionedMessage -Message $w.Message) {
                    $notProvisionedSeen = $true
                    Write-AssessmentLog -Level INFO -Message "Not licensed: $($w.Message)" -Section $sectionName -Collector $collector.Label
                    continue
                }
                Write-AssessmentLog -Level WARN -Message $w.Message -Section $sectionName -Collector $collector.Label
                if ($w.Message -match '401|403|Unauthorized|Forbidden|permission|consent') { $hasPermissionWarning = $true }
                $collectionIssue = New-CollectionIssue -Message $w.Message -Section $sectionName -Collector $collector.Label
                if ($collectionIssue) { $collectorIssues.Add($collectionIssue) }
            }
            # One failure, one issue (#1239)
            foreach ($mergedIssue in @(Merge-CollectionIssue -Issue @($collectorIssues))) { $issues.Add($mergedIssue) }

            $collectionWarnings = @($capturedWarnings | Where-Object { Test-CollectionWarning -Message $_.Message })
            if ($collectionWarnings.Count) { $errorMessage = @($collectionWarnings | ForEach-Object { Format-CollectionError -Message $_.Message }) -join '; ' }

            # #1049: checks that produced no row after a problem reported by this
            # tool's own code are recorded as not evaluated instead of vanishing
            # from the report and every score. Ownership comes from where the
            # warning was written, not its wording; Microsoft module warnings
            # never trigger it.
            $hadRows = ($null -ne $results -and @($results).Count -gt 0)
            $ownWarnings = @($capturedWarnings | Where-Object {
                if ($parallelOutput) { $_.IsOwn } else { Test-CollectorOwnWarning -Warning $_ -SourceRoot $projectRoot }
            })
            # A real collection problem names the backfilled checks' reason ahead of
            # a not-provisioned one, so only a purely unlicensed run backfills NotLicensed.
            $ownProblems = @($ownWarnings | Where-Object { -not (Test-NotProvisionedMessage -Message $_.Message) })
            $backfillWarning = @($ownProblems + $ownWarnings) | Select-Object -First 1
            $notEvaluated = @()
            if ($backfillWarning) {
                $notEvaluated = @(Get-NotEvaluatedResult -ScriptPath $scriptPath -Rows @($results) -Reason $backfillWarning.Message -Registry $global:M365AssessRegistry -CheckId $collectorCheckIds)
                if ($notEvaluated.Count) {
                    if (-not $errorMessage -and $ownProblems.Count) { $errorMessage = @($ownProblems | ForEach-Object { Format-CollectionError -Message $_.Message }) -join '; ' }
                    $results = @(@($results | Where-Object { $null -ne $_ }) + $notEvaluated)
                }
            }
            # Unknown rows caused by an unprovisioned workload are NotLicensed (#1246)
            $results = @(ConvertTo-NotLicensedResult -Rows @($results))
            if (@($results | Where-Object { $_ -and $_.PSObject.Properties['Status'] -and $_.Status -eq 'NotLicensed' }).Count) { $notProvisionedSeen = $true }
            # Structured signal: any not-evaluated (Unknown) row, whether from an
            # evidence gap or the backfill above, makes the collector Partial.
            $hasUnknownRows = @($results | Where-Object { $_ -and $_.PSObject.Properties['Status'] -and $_.Status -eq 'Unknown' }).Count -gt 0
            # Same list as the issues log, whether the collector or the backfill wrote the row (#1291).
            $unevaluatedIds = @(Get-UnevaluatedCheckId -Results @($results))
            if ($unevaluatedIds.Count) {
                Write-AssessmentLog -Level WARN -Message "$($unevaluatedIds.Count) check(s) not evaluated: $($unevaluatedIds -join ', ')" -Section $sectionName -Collector $collector.Label
            }

            if ($hadRows) {
                $itemCount = Export-AssessmentCsv -Path $csvPath -Data @($results) -Label $collector.Label
                $status = if ($collectionWarnings.Count -or $hasUnknownRows) { 'Partial' } else { 'Complete' }
                # Every Partial collector gets an entry in the issues log (#1239)
                $firstOwnWarning = if ($ownWarnings.Count) { $ownWarnings[0].Message } else { '' }
                $partialIssue = Get-PartialCollectorIssue -Status $status -Results @($results) -Message $firstOwnWarning `
                    -Section $sectionName -Collector $collector.Label -HasIssue:($collectorIssues.Count -gt 0)
                if ($partialIssue) { $issues.Add($partialIssue) }
            }
            else {
                $itemCount = 0
                if ($notEvaluated.Count) {
                    $itemCount = Export-AssessmentCsv -Path $csvPath -Data @($notEvaluated) -Label $collector.Label
                }
                if ($hasPermissionWarning -or $collectionWarnings.Count -or @($notEvaluated | Where-Object { $_.Status -ne 'NotLicensed' }).Count) {
                    $status = 'Failed'
                    $errorMessage = Format-CollectionError -Message $(if ($collectionWarnings.Count) { $collectionWarnings[0].Message } elseif ($ownWarnings.Count) { $ownWarnings[0].Message } else { $errorMessage })
                    Write-AssessmentLog -Level ERROR -Message "Collector returned no data after a collection error" `
                        -Section $sectionName -Collector $collector.Label -Detail $errorMessage
                }
                else {
                    $status = 'Complete'
                    Write-AssessmentLog -Level INFO -Message "No data returned" -Section $sectionName -Collector $collector.Label
                }
            }
            if ($status -eq 'Complete' -and $notProvisionedSeen -and -not $errorMessage) {
                $notLicensedCollectors.Add($collector.Label)
            }
        }
        catch {
            $errorMessage = $_.Exception.Message
            if (-not $errorMessage) { $errorMessage = $_.Exception.ToString() }
            if (Test-NotProvisionedMessage -Message $errorMessage) {
                # Stopped because the workload is not provisioned: its checks are
                # NotLicensed (written below) and the collector is Complete (#1246).
                $status = 'Complete'
                Write-AssessmentLog -Level INFO -Message "Not licensed: $errorMessage" -Section $sectionName -Collector $collector.Label
                if ($itemCount -eq 0) {
                    $itemCount = Write-NotEvaluatedCsv -ScriptPath $scriptPath -CsvPath $csvPath -Reason $errorMessage -Label $collector.Label -CheckId $collectorCheckIds
                }
                $notLicensedCollectors.Add($collector.Label)
                $errorMessage = ''
            }
            elseif ($errorMessage -match '403|Forbidden|Insufficient privileges') {
                $status = 'Skipped'
                Write-AssessmentLog -Level WARN -Message "Insufficient permissions" -Section $sectionName -Collector $collector.Label -Detail $errorMessage
                $issues.Add([PSCustomObject]@{
                    Severity     = 'WARNING'
                    Section      = $sectionName
                    Collector    = $collector.Label
                    Description  = 'Insufficient permissions'
                    ErrorMessage = Format-CollectionError -Message $errorMessage
                    Action       = Get-RecommendedAction -ErrorMessage $errorMessage
                })
            }
            elseif ($errorMessage -match 'not found|not installed|not connected') {
                $status = 'Skipped'
                Write-AssessmentLog -Level WARN -Message "Prerequisite not met" -Section $sectionName -Collector $collector.Label -Detail $errorMessage
                $issues.Add([PSCustomObject]@{
                    Severity     = 'WARNING'
                    Section      = $sectionName
                    Collector    = $collector.Label
                    Description  = 'Prerequisite not met'
                    ErrorMessage = Format-CollectionError -Message $errorMessage
                    Action       = Get-RecommendedAction -ErrorMessage $errorMessage
                })
            }
            else {
                $status = 'Failed'
                Write-AssessmentLog -Level ERROR -Message "Collector failed" -Section $sectionName -Collector $collector.Label -Detail $(if ($parallelOutput.Failure) { $parallelOutput.Failure.Detail } else { $_.Exception.ToString() })
                $issues.Add([PSCustomObject]@{
                    Severity     = 'ERROR'
                    Section      = $sectionName
                    Collector    = $collector.Label
                    Description  = 'Collector error'
                    ErrorMessage = Format-CollectionError -Message $errorMessage
                    Action       = Get-RecommendedAction -ErrorMessage $errorMessage
                })
            }
            # The log above keeps the full error; the summary and console get one line.
            $errorMessage = Format-CollectionError -Message $errorMessage
        }

        if ($status -in @('Failed', 'Skipped') -and $itemCount -eq 0 -and $errorMessage) {
            # A collector that stopped with an error still accounts for its
            # checks, as not evaluated (#1049).
            $itemCount = Write-NotEvaluatedCsv -ScriptPath $scriptPath -CsvPath $csvPath -Reason $errorMessage -Label $collector.Label -CheckId $collectorCheckIds
        }

        $collectorEnd = Get-Date
        $duration = if ($parallelOutput) { [timespan]::FromSeconds($parallelOutput.Seconds) } else { $collectorEnd - $collectorStart }

        $summaryResults.Add([PSCustomObject]@{
            Section   = $sectionName
            Collector = $collector.Label
            FileName  = "$($collector.Name).csv"
            Status    = $status
            Items     = $itemCount
            Duration  = Format-ElapsedTime -Duration $duration
            Error     = $errorMessage
        })

        # A second output with its own label becomes a source table in the report.
        if ($collector.ContainsKey('SecondaryLabel')) {
            $secondaryCsvPath = Join-Path -Path $assessmentFolder -ChildPath "$($collector.SecondaryName).csv"
            if (Test-Path -LiteralPath $secondaryCsvPath -PathType Leaf) {
                $summaryResults.Add([PSCustomObject]@{
                    Section   = $sectionName
                    Collector = $collector.SecondaryLabel
                    FileName  = "$($collector.SecondaryName).csv"
                    Status    = 'Complete'
                    Items     = @(Import-Csv -LiteralPath $secondaryCsvPath).Count
                    Duration  = '00:00'
                    Error     = ''
                })
            }
        }

        $resultMessage = if ($status -eq 'Complete' -and $notLicensedCollectors.Contains($collector.Label)) { 'Not licensed' } else { $errorMessage }
        Show-CollectorResult -Label $collector.Label -Status $status -Items $itemCount -DurationSeconds $duration.TotalSeconds -ErrorMessage $resultMessage
        Write-AssessmentLog -Level INFO -Message "Completed: $($collector.Label) — $status, $itemCount items, $($duration.TotalSeconds.ToString('F1'))s" -Section $sectionName -Collector $collector.Label
    }

    # DNS Authentication runs before adoption scoring or after the last section.
    if ($sectionName -eq 'Email') {
        $script:runDnsAuthentication = $true
        # Cache accepted domains and DKIM data for deferred DNS checks (avoids EXO session timeout)
        if (-not $SkipConnection) {
            try {
                $script:cachedAcceptedDomains = @(Get-AcceptedDomain -ErrorAction Stop)
                Write-AssessmentLog -Level INFO -Message "Cached $($script:cachedAcceptedDomains.Count) accepted domain(s) for deferred DNS" -Section 'Email'
            }
            catch {
                Write-AssessmentLog -Level WARN -Message "Could not cache accepted domains: $($_.Exception.Message)" -Section 'Email'
            }
            try {
                $script:cachedDkimConfigs = @(Get-DkimSigningConfig -ErrorAction Stop)
                Write-AssessmentLog -Level INFO -Message "Cached $($script:cachedDkimConfigs.Count) DKIM config(s) for deferred DNS" -Section 'Email'
            }
            catch {
                Write-Verbose "Could not cache DKIM configs: $($_.Exception.Message)"
            }
        }
    }
}

# ------------------------------------------------------------------
# Deferred DNS checks (runs after all sections, uses prefetch cache)
# ------------------------------------------------------------------

# Deferred DNS checks -- extracted to Orchestrator/Invoke-DnsAuthentication.ps1
if ($script:runDnsAuthentication) {
    Invoke-DnsAuthentication -AssessmentFolder $assessmentFolder -ProjectRoot $projectRoot -SummaryResults $summaryResults -Issues $issues -DnsCollector $dnsCollector
}

# The security checks end here, even if Email and its DNS checks were skipped.
if (Get-Command -Name Complete-CheckProgress -ErrorAction SilentlyContinue) {
    Complete-CheckProgress
}

# ------------------------------------------------------------------
# Collect additional opt-in site evidence before the summary is sealed
# ------------------------------------------------------------------
if ($collectReviewEvidence -and ($SkipConnection -or $connectedServices.Contains('Graph'))) {
    $expectedTenant = if ($reviewTenant) { $reviewTenant } else { $TenantId }
    try { $reviewTenant = Resolve-SharePointReviewTenant -TenantId $expectedTenant }
    catch {
        & $skipSharePointReview $_.Exception.Message
        $reviewEnabled = $collectReviewEvidence = $SharePointReview = $false
    }
}
if ($collectReviewEvidence) {
    $reviewArgs = & $getReviewParams $reviewTenant
    Show-Milestone -Text 'Finishing the SharePoint review'
    $reviewDone = $parallel -and (Receive-ParallelSharePointReview -State $parallel -Parameter $reviewArgs -AssessmentFolder $assessmentFolder -SummaryResults $summaryResults)
    if (-not $reviewDone) { Invoke-SharePointReview @reviewArgs -SummaryResults $summaryResults }
}

if ($parallel) {
    foreach ($message in @(Stop-ParallelCollection -State $parallel -GraceSeconds 10)) {
        Write-AssessmentLog -Level WARN -Message "Parallel collection: $message Its collectors ran in another session."
    }
    $parallel = $null
}
Show-Milestone -Text 'Collection finished. Building the report'

$overallEnd = Get-Date
$overallDuration = $overallEnd - $overallStart

$summarySuffix = if ($script:domainPrefix) { "_$($script:domainPrefix)" } else { '' }
$summaryCsvPath = Join-Path -Path $assessmentFolder -ChildPath "_Assessment-Summary${summarySuffix}.csv"
# Issue #867: prepend a comment header row so the version + timestamp travel
# with the CSV. Lines starting with '#' are treated as comments by sensible
# CSV parsers (pandas read_csv comment='#', PowerShell Import-Csv trips on
# them but 99% of actual consumers use Excel/Python/Power BI which handle it).
$summaryHeader = "# M365-Assess v$($script:AssessmentVersion) -- generated $((Get-Date).ToUniversalTime().ToString('o'))"
$summaryCsvBody = $summaryResults | ConvertTo-Csv
Set-Content -Path $summaryCsvPath -Value (@($summaryHeader) + @($summaryCsvBody)) -Encoding UTF8

# ------------------------------------------------------------------
# Export issue report (if any issues exist)
# ------------------------------------------------------------------
if ($issues.Count -gt 0) {
    $issueFileSuffix = if ($script:domainPrefix) { "_$($script:domainPrefix)" } else { '' }
    $script:issueFileName = "_Assessment-Issues${issueFileSuffix}.log"
    $issueReportPath = Join-Path -Path $assessmentFolder -ChildPath $script:issueFileName
    Export-IssueReport -Path $issueReportPath -Issues @($issues) -TenantName $TenantId -OutputPath $assessmentFolder -Version $script:AssessmentVersion
    Write-AssessmentLog -Level INFO -Message "Issue report exported: $issueReportPath ($($issues.Count) issues)"
}

# Checks that wait on the same setup step, for the log and the console summary (#1465)
. (Join-Path -Path $projectRoot -ChildPath 'Common/Resolve-SetupStep.ps1')
$waitingGroups = @(Get-WaitingCheckGroup -AssessmentFolder $assessmentFolder)
foreach ($group in $waitingGroups) {
    Write-AssessmentLog -Level INFO -Message "$($group.Checks) check(s) wait on this step: $($group.Title). Run: $($group.Command) (who can do it: $($group.Role))"
}

Write-AssessmentLog -Level INFO -Message "Assessment complete. Duration: $(Format-ElapsedTime -Duration $overallDuration). Summary CSV: $summaryCsvPath"

# ------------------------------------------------------------------
# Baseline: save and/or compare
# ------------------------------------------------------------------
$driftReport         = @()
$driftBaselineLabel  = ''
$driftBaselineTimestamp = ''
$driftEvaluated      = $false

# C1 #780: resolve canonical tenant identity once for all baseline operations.
# GUID becomes the folder key; the rest enriches the manifest.
$tenantIdentity = Resolve-TenantIdentity -TenantIdInput $TenantId -Environment $M365Environment

# The redesigned report uses the comparator's actual pairings.
$comparisonOptions = @{}
if ($ReportMode -ne 'Legacy' -and ($CompareBaseline -or $AutoBaseline)) {
    $comparisonOptions = @{
        ComparisonContext = @{ mode = 'named' }
        TenantGuid = $tenantIdentity.Guid
        TenantId = $TenantId
    }
}
# Sections that ran only in the baseline or only now are left out of drift (#1232).
$comparisonOptions['Sections'] = @($Section | ForEach-Object { $_ })

# Assessor decisions: check the tenant match now that the GUID is known, and with
# -AutoBaseline carry over the ones saved earlier. This runs before baselines are
# saved, so each baseline holds the decisions its run used.
if ($AssessmentDecisionsPath -or $AutoBaseline) {
    Save-RunDecision -AssessmentFolder $assessmentFolder -OutputFolder $OutputFolder -Path $AssessmentDecisionsPath `
        -TenantIdentity $tenantIdentity -UseSaved:($AutoBaseline -and -not $SkipSavedDecisions)
}

$reviewPrevious = $null
$reviewBaseline = $null
$inventorySnapshot = $null
$inventoryChanges = $null
if ($CompareBaseline -or $AutoBaseline -or $SaveBaseline) {
    . (Join-Path -Path $projectRoot -ChildPath 'Orchestrator/SharePointReviewBaseline.ps1')
    $reviewBaseline = @{
        TenantId = $tenantIdentity.Guid
        AssessmentFolder = $assessmentFolder
        SummaryResults = $summaryResults
    }
    . (Join-Path -Path $projectRoot -ChildPath 'Orchestrator/InventoryBaseline.ps1')
    if ($tenantIdentity.Guid) {
        try { $inventorySnapshot = Get-InventorySnapshot @reviewBaseline }
        catch { Write-Warning "Accounts, roles and devices could not be prepared for comparison: $($_.Exception.Message)" }
    }
}
if ($SaveBaseline) {
    # Issue #809: -SaveBaseline is a switch; -BaselineLabel supplies an optional
    # custom label. Without -BaselineLabel, auto-generate 'manual-<timestamp>'.
    $resolvedLabel = if ($BaselineLabel) {
        $BaselineLabel
    } else {
        "manual-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    }
    Write-AssessmentLog -Level INFO -Message "Saving baseline '$resolvedLabel'..."
    $savedBaselineDir = Export-AssessmentBaseline `
        -AssessmentFolder $assessmentFolder `
        -OutputFolder $OutputFolder `
        -Label $resolvedLabel `
        -TenantId $TenantId `
        -TenantGuid $tenantIdentity.Guid `
        -DisplayName $tenantIdentity.DisplayName `
        -PrimaryDomain $tenantIdentity.PrimaryDomain `
        -Environment $tenantIdentity.Environment `
        -Sections @($Section | ForEach-Object { $_ }) `
        -Version $script:AssessmentVersion `
        -RegistryVersion (Get-RegistryVersion -ProjectRoot $projectRoot)
    if ($tenantIdentity.Guid -and ($collectReviewEvidence -or
        (Test-Path -LiteralPath (Join-Path $savedBaselineDir '_SharePoint-Review.json')))) {
        try { Save-SharePointReviewBaseline @reviewBaseline -BaselineFolder $savedBaselineDir }
        catch { Write-Warning 'SharePoint baseline could not be saved. Do not use this label for permission comparison.' }
    }
    if ($inventorySnapshot) {
        try { Save-InventoryBaseline -BaselineFolder $savedBaselineDir -Snapshot $inventorySnapshot }
        catch { Write-Warning "The baseline could not save accounts, roles and devices: $($_.Exception.Message)" }
    }
    Write-AssessmentLog -Level INFO -Message "Baseline saved: $savedBaselineDir"
}

if ($CompareBaseline) {
    $baselineFolder = Resolve-BaselineFolder `
        -OutputFolder $OutputFolder `
        -Label $CompareBaseline `
        -TenantGuid $tenantIdentity.Guid `
        -TenantId $TenantId
    if (Test-Path -Path $baselineFolder -PathType Container) {
        Write-AssessmentLog -Level INFO -Message "Comparing against baseline '$CompareBaseline'..."
        $driftReport = @(Compare-AssessmentBaseline @comparisonOptions `
            -AssessmentFolder $assessmentFolder `
            -BaselineFolder $baselineFolder `
            -AssessmentVersion $script:AssessmentVersion `
            -RegistryVersion (Get-RegistryVersion -ProjectRoot $projectRoot))
        $reviewPrevious = $baselineFolder
        $driftBaselineLabel = $CompareBaseline
        $metaPath = Join-Path -Path $baselineFolder -ChildPath 'manifest.json'
        if (Test-Path -Path $metaPath) {
            try {
                $meta = Get-Content -Path $metaPath -Raw | ConvertFrom-Json
                $driftBaselineTimestamp = $meta.SavedAt
            }
            catch { Write-Verbose "Drift: could not read baseline manifest: $_" }
        }
        $driftEvaluated = $true
        Write-AssessmentLog -Level INFO -Message "Drift analysis: $($driftReport.Count) changes detected vs baseline '$CompareBaseline'"
    }
    else {
        Write-Warning "Baseline '$CompareBaseline' not found at '$baselineFolder'. Skipping drift analysis."
    }
}

# ------------------------------------------------------------------
# AutoBaseline — save dated snapshot and compare to previous auto-*
# ------------------------------------------------------------------
if ($AutoBaseline) {
    $autoLabel = "auto_$(Get-Date -Format 'yyyy-MM-ddTHH-mm-ss')"
    # C1 #780: prefer GUID-keyed folder names; fall back to legacy
    # TenantId-based regex for finding pre-v2.9.0 auto baselines.
    $folderSuffix = if ($tenantIdentity.Guid) { $tenantIdentity.Guid -replace '[^\w\-]', '' } else { $TenantId -replace '[^\w\.\-]', '_' }
    $legacySuffix = $TenantId -replace '[^\w\.\-]', '_'
    $sections = @($Section | ForEach-Object { $_ })
    Export-AssessmentBaseline `
        -AssessmentFolder $assessmentFolder `
        -OutputFolder $OutputFolder `
        -TenantId $TenantId `
        -TenantGuid $tenantIdentity.Guid `
        -DisplayName $tenantIdentity.DisplayName `
        -PrimaryDomain $tenantIdentity.PrimaryDomain `
        -Environment $tenantIdentity.Environment `
        -Label $autoLabel `
        -Sections $sections `
        -Version $script:AssessmentVersion `
        -RegistryVersion (Get-RegistryVersion -ProjectRoot $projectRoot)
    if ($tenantIdentity.Guid -and $collectReviewEvidence) {
        $reviewDestination = Join-Path -Path $OutputFolder -ChildPath "Baselines/${autoLabel}_${folderSuffix}"
        try { Save-SharePointReviewBaseline @reviewBaseline -BaselineFolder $reviewDestination }
        catch { Write-Warning 'The automatic baseline could not save SharePoint permissions. Other results are still available.' }
    }
    if ($inventorySnapshot) {
        $inventoryDestination = Join-Path -Path $OutputFolder -ChildPath "Baselines/${autoLabel}_${folderSuffix}"
        try { Save-InventoryBaseline -BaselineFolder $inventoryDestination -Snapshot $inventorySnapshot }
        catch { Write-Warning "The automatic baseline could not save accounts, roles and devices: $($_.Exception.Message)" }
    }
    Write-AssessmentLog -Level INFO -Message "AutoBaseline saved: $autoLabel"

    # Compare to most recent previous auto-snapshot for this tenant. Search
    # the canonical GUID-keyed names first, then legacy TenantId names.
    $suffixPattern = "(?:$([regex]::Escape($folderSuffix))|$([regex]::Escape($legacySuffix)))"
    $autoPattern = "^auto_.*_${suffixPattern}$"
    $prevAuto = Get-ChildItem -Path (Join-Path $OutputFolder 'Baselines') -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $autoPattern -and $_.Name -ne "${autoLabel}_${folderSuffix}" } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($prevAuto) {
        $reviewPrevious = $prevAuto.FullName
        if ($ReportMode -ne 'Legacy') { $comparisonOptions.ComparisonContext = @{ mode = 'automatic' } }
        $driftBaselineTimestamp = ''
        Write-AssessmentLog -Level INFO -Message "AutoBaseline: comparing to $($prevAuto.Name)..."
        $driftReport = @(Compare-AssessmentBaseline @comparisonOptions `
            -AssessmentFolder $assessmentFolder `
            -BaselineFolder $prevAuto.FullName `
            -AssessmentVersion $script:AssessmentVersion `
            -RegistryVersion (Get-RegistryVersion -ProjectRoot $projectRoot))
        # Strip either suffix off the label for display
        $driftBaselineLabel = $prevAuto.Name -replace "_${suffixPattern}$", ''
        try {
            $meta = Get-Content -Path (Join-Path $prevAuto.FullName 'manifest.json') -Raw | ConvertFrom-Json
            $driftBaselineTimestamp = $meta.SavedAt
        }
        catch { Write-Verbose "AutoBaseline: could not read previous manifest: $_" }
        $driftEvaluated = $true
        Write-AssessmentLog -Level INFO -Message "AutoBaseline drift: $($driftReport.Count) changes vs $($prevAuto.Name)"
    }
}

# ------------------------------------------------------------------
# Who and what is new since the baseline: accounts, roles, apps, mailbox access and devices (#1461).
if ($reviewPrevious -and $inventorySnapshot) {
    try {
        $inventoryChanges = Compare-InventoryBaseline -BaselineFolder $reviewPrevious -Snapshot $inventorySnapshot
        $highRisk = @($inventoryChanges.changes | Where-Object { $_.risk -eq 'High' }).Count
        Write-AssessmentLog -Level INFO -Message "Inventory comparison: $($inventoryChanges.changes.Count) changes to accounts, roles, access and devices, $highRisk of them high risk"
    }
    catch { Write-Warning "Accounts, roles and devices could not be compared with the baseline: $($_.Exception.Message)" }
}

# ------------------------------------------------------------------
# Preserve comparison records separately from the control score and CheckId drift.
# Rebuild the summary before provenance is sealed so both report modes see them.
if ($reviewPrevious -and $tenantIdentity.Guid -and ($collectReviewEvidence -or
    (Test-Path -LiteralPath (Join-Path $reviewPrevious '_SharePoint-Review.json') -PathType Leaf))) {
    try {
        $changes = @(Compare-SharePointReviewBaseline @reviewBaseline -BaselineFolder $reviewPrevious)
        if ($changes.Count) {
            $changes | Export-Csv -LiteralPath (Join-Path $assessmentFolder '31c-SharePoint-Changes.csv')
            $summaryResults.Add([pscustomobject]@{
                Section = 'Collaboration'
                Collector = 'SharePoint permission changes'
                FileName = '31c-SharePoint-Changes.csv'
                Status = 'Complete'
                Items = $changes.Count
                Duration = ''
                Error = ''
            })
            $summaryCsvBody = $summaryResults | ConvertTo-Csv
            Set-Content -LiteralPath $summaryCsvPath -Value (@($summaryHeader) + @($summaryCsvBody)) -Encoding UTF8
        }
    } catch {
        Write-Warning 'SharePoint permission comparison unavailable. Check baseline identity, scope and integrity.'
    }
}

# Record service sign-ins and non-Graph requirements next to the Graph
# permission map, so the report's Permissions tab covers more than Graph.
# ------------------------------------------------------------------
if (-not $SkipConnection -and (Get-Command -Name Update-PermissionDeficitsAccess -ErrorAction SilentlyContinue)) {
    try {
        Update-PermissionDeficitsAccess -OutputFolder $assessmentFolder -ActiveSections $Section `
            -SectionServiceMap $sectionServiceMap -ServiceSignIns $serviceSignIns -AuthMode $accessAuthMode `
            -DirectoryRoles $script:assessmentDirectoryRoles -WorkloadAccess $workloadAccess -SkipPurview:$SkipPurview
    }
    catch {
        Write-AssessmentLog -Level WARN -Message "Could not record service access for the Permissions tab: $($_.Exception.Message)"
    }
}

# ------------------------------------------------------------------
# Company logo for white label reports. Saved on every connected run so a white
# label report can also be generated later from the folder.
# ------------------------------------------------------------------
if ($tenantIdentity.Source -eq 'Graph' -and (Get-Command -Name Save-TenantLogo -ErrorAction SilentlyContinue)) {
    $tenantLogo = Save-TenantLogo -TenantId $tenantIdentity.Guid -OutputFolder $assessmentFolder
    $logoMessage = if ($tenantLogo) { "Company logo saved: $(Split-Path -Leaf $tenantLogo)" } else { 'No company logo available from the tenant branding.' }
    Write-AssessmentLog -Level INFO -Message $logoMessage
}

# ------------------------------------------------------------------
# Generate HTML report
# ------------------------------------------------------------------
$reportScriptPath = Join-Path -Path $projectRoot -ChildPath 'Common\Export-AssessmentReport.ps1'
if (Test-Path -Path $reportScriptPath) {
    try {
        # QuickScan: default to compact report unless the user explicitly overrode it
        if ($QuickScan -and -not $PSBoundParameters.ContainsKey('CompactReport')) {
            $CompactReport = $true
        }

        $reportParams = @{
            AssessmentFolder = $assessmentFolder
        }
        if ($script:domainPrefix) { $reportParams['TenantName'] = $script:domainPrefix }
        elseif ($TenantId)        { $reportParams['TenantName'] = $TenantId }
        # Connected tenant GUID: lets the bridge JSON identify the tenant when the
        # Tenant section did not run (#1061).
        if ($script:resolvedTenantId) { $reportParams['TenantId'] = "$($script:resolvedTenantId)" }
        $reportParams['ReportTheme']   = $ReportTheme
        $reportParams['ReportDensity'] = $ReportDensity
        if ($WhiteLabel)        { $reportParams['WhiteLabel']        = $true }
        if ($LogoPath)          { $reportParams['LogoPath']          = $LogoPath }
        if ($BrandColor)        { $reportParams['BrandColor']        = $BrandColor }
        $reportParams['ReportMode'] = $ReportMode
        if ($ReportMode -ne 'Legacy') {
            # Forward explicit false so standalone QuickScan defaults cannot erase the opt-out.
            $reportParams['CompactReport'] = [bool]$CompactReport
        }
        elseif ($CompactReport) { $reportParams['CompactReport'] = $true }
        if ($OpenReport)        { $reportParams['OpenReport']        = $true }
        if ($QuickScan)         { $reportParams['QuickScan']         = $true }
        if ($IncludeTrend)      { $reportParams['IncludeTrend']      = $true }
        if ($HeadlineFramework) { $reportParams['HeadlineFramework'] = $HeadlineFramework }
        if ($ApplicableFramework) { $reportParams['ApplicableFramework'] = $ApplicableFramework }
        $reportParams['DecisionWarningDays'] = $DecisionWarningDays
        if ($driftReport.Count -gt 0 -or $driftBaselineLabel) {
            if ($ReportMode -ne 'Legacy') { $reportParams['DriftContext'] = $comparisonOptions.ComparisonContext }
            $reportParams['DriftReport']            = $driftReport
            $reportParams['DriftBaselineLabel']     = $driftBaselineLabel
            $reportParams['DriftBaselineTimestamp'] = $driftBaselineTimestamp
            if ($inventoryChanges -and $ReportMode -ne 'Legacy') { $reportParams['InventoryChanges'] = $inventoryChanges }
        }

        # Merge the warning stream so a skipped or degraded artifact (for example a
        # failed bridge JSON export) lands in the log at WARN, not only on screen.
        $reportOutput = & $reportScriptPath @reportParams 3>&1
        foreach ($line in $reportOutput) {
            if ($line -is [System.Management.Automation.WarningRecord]) {
                Write-AssessmentLog -Level WARN -Message "Report: $($line.Message)"
                Write-Warning $line.Message
            }
            else {
                Write-AssessmentLog -Level INFO -Message $line
            }
        }
    }
    catch {
        # Surface report-generation failures to BOTH the log file AND the console.
        # This block exists so a partial-data run still leaves the per-collector
        # CSVs on disk, but a SILENT failure here means consultants run a 5-minute
        # assessment and never find out the report didn't generate. Show it.
        $msg = "HTML report generation failed: $($_.Exception.Message)"
        Write-AssessmentLog -Level WARN -Message $msg
        Write-Warning $msg
        Write-Host "    See $script:logFilePath for the full error context." -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------------
# OSCAL assessment-results (#960): from the bridge JSON, before sealing
# ------------------------------------------------------------------
foreach ($oscalFw in @($OscalFramework)) {
    if (-not $oscalFw) { continue }
    try {
        $oscalPath = Export-M365AssessmentOscal -AssessmentFolder $assessmentFolder -Framework $oscalFw
        Write-AssessmentLog -Level INFO -Message "OSCAL assessment-results ($oscalFw): $oscalPath"
    }
    catch {
        $msg = "OSCAL export ($oscalFw) failed: $($_.Exception.Message)"
        Write-AssessmentLog -Level WARN -Message $msg
        Write-Warning $msg
    }
}

# ------------------------------------------------------------------
# Disconnect services
# ------------------------------------------------------------------
if (-not $SkipConnection) {
    Disconnect-AssessmentService -Services @($connectedServices)
}

# ------------------------------------------------------------------
# CI gate (#954): evaluate before sealing so _Gate-Result.json is part of
# the sealed artifact set.
# ------------------------------------------------------------------
if ($FailOn) {
    $gateParams = @{
        AssessmentFolder = $assessmentFolder
        FailOn           = $FailOn
        DriftReport      = @($driftReport)
        DriftEvaluated   = $driftEvaluated
        BaselineLabel    = $driftBaselineLabel
        SummaryResults   = @($summaryResults)
    }
    $gateResult = Get-AssessmentGateResult @gateParams
    Write-AssessmentLog -Level INFO -Message "Gate (-FailOn $($FailOn -join ',')): $($gateResult.outcome), exit code $($gateResult.exitCode)"
    $null = Write-AssessmentGateResult -GateResult $gateResult -AssessmentFolder $assessmentFolder 6>$null
}

# ------------------------------------------------------------------
# Seal outputs only after service cleanup has finished writing the log.
# Evidence packaging and the console summary must not mutate sealed files.
# ------------------------------------------------------------------
try {
    $registryVersion = ''
    try {
        $regManifest = Join-Path -Path $projectRoot -ChildPath 'controls/registry.json'
        if (Test-Path -Path $regManifest) {
            $regJson = Get-Content -Raw -Path $regManifest | ConvertFrom-Json
            $registryVersion = if ($regJson.dataVersion) { $regJson.dataVersion } else { '' }
        }
    } catch { Write-Verbose "Could not read registry dataVersion: $($_.Exception.Message)" }

    $tenantNameForProv = if ($script:domainPrefix) { $script:domainPrefix } else { $TenantId }
    $provenance = [ordered]@{
        toolName              = 'M365-Assess'
        toolVersion           = $script:AssessmentVersion
        registryDataVersion   = $registryVersion
        generatedAtUtc        = (Get-Date).ToUniversalTime().ToString('o')
        tenantId              = if ($tenantIdentity -and $tenantIdentity.Guid) { $tenantIdentity.Guid } else { $TenantId }
        tenantDisplayName     = if ($tenantIdentity -and $tenantIdentity.DisplayName) { $tenantIdentity.DisplayName } else { '' }
        tenantPrimaryDomain   = if ($tenantIdentity -and $tenantIdentity.PrimaryDomain) { $tenantIdentity.PrimaryDomain } else { '' }
        tenantNameSlug        = $tenantNameForProv
        environment           = $M365Environment
        sectionsRun           = @($Section)
        collectorsRun         = @($summaryResults).Count
        durationSeconds       = [int]$overallDuration.TotalSeconds
    }
    . (Join-Path -Path $projectRoot -ChildPath 'Common/Complete-AssessmentArtifacts.ps1')
    $artifactParams = @{
        AssessmentFolder = $assessmentFolder
        Provenance = $provenance
        EvidencePackage = $EvidencePackage
        Redact = $Redact
    }
    $null = Complete-AssessmentArtifacts @artifactParams
}
catch {
    Write-AssessmentLog -Level WARN -Message "Failed to finalize assessment artifacts: $($_.Exception.Message)"
    Write-Warning "Failed to finalize assessment artifacts: $($_.Exception.Message)"
}

# ------------------------------------------------------------------
# Console summary
# ------------------------------------------------------------------
Show-AssessmentSummary -SummaryResults @($summaryResults) -Issues @($issues) -Duration $overallDuration -AssessmentFolder $assessmentFolder -SectionCount $Section.Count -Version $script:AssessmentVersion -NotLicensed @($notLicensedCollectors) -Waiting $waitingGroups

# Summary is exported to _Assessment-Summary.csv for programmatic access

# ------------------------------------------------------------------
# Drift / gate alert (#954 phase 3). Posting never changes the outcome.
# ------------------------------------------------------------------
if ($AlertWebhook) {
    $alertParams = @{
        Uri               = $AlertWebhook
        WebhookType       = $AlertWebhookType
        AlertOn           = $AlertOn
        TenantLabel       = if ($tenantIdentity -and $tenantIdentity.DisplayName) { $tenantIdentity.DisplayName } else { $TenantId }
        DriftReport       = @($driftReport)
        DriftEvaluated    = $driftEvaluated
        BaselineLabel     = $driftBaselineLabel
        GateResult        = $gateResult
        AssessmentFolder  = $assessmentFolder
        AssessmentVersion = $script:AssessmentVersion
    }
    $alertOutcome = Send-AssessmentAlert @alertParams
    if ($alertOutcome) { Write-AssessmentLog -Level INFO -Message "Alert webhook: $alertOutcome" }
}

}
catch {
    $gateRunError = $_.Exception.Message
    $gateRunRecord = $_
    throw
}
finally {
    # Still set only when the run stopped early (an error or Ctrl+C).
    if ($parallel) {
        $null = Stop-ParallelCollection -State $parallel
        # The unfinished SharePoint review, if there was one.
        Remove-Item -LiteralPath (Join-Path -Path $assessmentFolder -ChildPath '.sharepoint-review') -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($FailOn -and -not $gateNotApplicable) {
        if ($gateRunError -or -not $gateResult) {
            $reason = if ($gateRunError) { $gateRunError } else { 'the run stopped before the gate was evaluated' }
            $gateResult = Get-AssessmentGateResult -FailOn $FailOn -RunError $reason
            Write-AssessmentGateResult -GateResult $gateResult -AssessmentFolder $assessmentFolder
        }
        else {
            Write-AssessmentGateResult -GateResult $gateResult
        }
        if ($NonInteractive -or -not [Environment]::UserInteractive) {
            # An exit inside finally replaces the in-flight exception, so print it first.
            if ($gateRunRecord) { Write-Error -ErrorRecord $gateRunRecord -ErrorAction Continue }
            exit $gateResult.exitCode
        }
        if (-not $gateRunError) { $gateResult }
    }
}

} # end function Invoke-M365Assessment

# ------------------------------------------------------------------
# Backward-compatible direct invocation: when this script is called
# directly (not dot-sourced from the module .psm1), invoke the
# function so '.\Invoke-M365Assessment.ps1 -Section Tenant ...' works.
# ------------------------------------------------------------------
if ($MyInvocation.InvocationName -ne '.') {
    Invoke-M365Assessment @args
}
