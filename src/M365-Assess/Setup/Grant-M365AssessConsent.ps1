# Dot-source permission definitions
. "$PSScriptRoot\PermissionDefinitions.ps1"

function Grant-M365AssessConsent {
    <#
    .SYNOPSIS
        SETUP CMDLET (tenant-mutating). Creates and configures an Entra ID app
        registration with all permissions required by M365-Assess.
    .DESCRIPTION
        WARNING -- This is a SETUP cmdlet, not an assessment cmdlet. Unlike
        Invoke-M365Assessment (and the Get-M365* read-only collectors), this
        function MUTATES tenant configuration: it creates app registrations,
        assigns API permissions, grants admin consent, and adds directory-role
        / Exchange-RBAC group memberships. ConfirmImpact is High; the cmdlet
        prompts for confirmation by default. Use -Force to bypass the prompt
        in scripted scenarios where confirmation is provably consented out of
        band.

        Grants Microsoft Graph application permissions, Exchange.ManageAsApp on
        Office 365 Exchange Online (in GCC High and DoD also on Microsoft Exchange
        Online Protection, for Purview),
        Entra directory roles and Exchange Online role group membership.

        The Entra roles are read-only: Security Reader and Global Reader. Use
        -LeastPrivilege for customer assessments. The default also adds the app
        to the write-capable Exchange role group Compliance Management, for the
        audit log searches. The assessment itself only reads configuration.

        Use -AdminUpn for delegated setup. A Global Administrator can complete
        every step. Application Administrator alone cannot grant Microsoft Graph
        application permissions or assign Entra directory roles. An admin consent
        link covers API permissions only. Run this command to finish onboarding.

        Setup uses one process-scoped Graph sign-in and disconnects it after
        assignment. Exchange writes use the module from this run's sign-in
        only after its tenant matches the Graph tenant.

        Re-run with the same -ClientId to repair an existing registration.
        Existing assignments are preserved. Review ConfigurationStatus,
        ServicePermissions, ComplianceRoles and ExoRoleGroups before handoff.
    .PARAMETER TenantId
        Tenant ID or domain (e.g. 'contoso.onmicrosoft.com').
    .PARAMETER M365Environment
        Cloud used for Graph and Exchange setup. Use gcchigh or dod for
        government tenants in those environments. Defaults to commercial.
    .PARAMETER CreateNew
        Creates a new App Registration and self-signed certificate from scratch.
        Uses a delegated admin sign-in for creation and permission assignment.
    .PARAMETER ClientId
        Application (Client) ID of the App Registration being configured.
    .PARAMETER AppDisplayName
        Display name of the App Registration. When used with -CreateNew, specifies
        the name for the new app (default: 'M365-Assess-Reader').
    .PARAMETER CertificateThumbprint
        Thumbprint of the certificate in Cert:\CurrentUser\My used for app-only
        Graph authentication. Must also be uploaded to the App Registration.
        Omit for delegated repairs with -AdminUpn or when using -CreateNew.
    .PARAMETER CertificateExpiryYears
        Number of years before the generated certificate expires. Default: 2.
        Only used with -CreateNew.
    .PARAMETER CertificatePath
        Path to a public-key certificate file (.cer) supplied by the assessor.
        Only used with -CreateNew. The app registration is created with this
        public key instead of a certificate generated on this machine, so the
        private key never enters the customer environment. Use this when an
        outside assessor runs the assessment: the customer's administrator runs
        setup, then sends the assessor the Tenant ID and Client ID printed at
        the end. No connection profile is saved, because this machine cannot
        sign in as the app. Requires -AdminUpn.
    .PARAMETER AssessorName
        Name of the organization performing the assessment, for example
        'Point Solutions Security'. Names the new app
        '<AssessorName> - M365 Security Assessment' unless -AppDisplayName is
        also given, and is written to the app's Notes field so the customer can
        see who the app belongs to and how to remove it.
    .PARAMETER MultiTenantApp
        Used with -ClientId. The app registration lives in the assessor's own
        tenant (a multi-tenant app), so it has no app registration in this
        tenant, only an enterprise application (service principal). Setup
        creates that service principal if it doesn't exist yet, then grants the
        same API permissions, directory roles and Exchange role groups to it. No
        certificate or secret is involved on this side. Requires -AdminUpn.
        Remove access later by deleting the enterprise application.
    .PARAMETER LeastPrivilege
        Skips the write-capable Exchange role group Compliance Management.
        Global Reader, Security Reader and View-Only Organization Management are
        still assigned. Without the group, the app cannot search the audit log:
        IOC-AUDITOFF-001 reports Unknown, Outside activity shows only mail, and
        the SOC 2 evidence has no sharing (E-05) or DLP (E-07) events.

        With or without this switch, setup no longer assigns Compliance
        Administrator. Without that role COMPLIANCE-COMMS-001 (Communication
        Compliance) can report Unknown. Assign the role yourself in Entra ID if
        you need that check. Setup removes nothing from an app that already has
        the role, but warns and says where to remove it.
    .PARAMETER AdminUpn
        Administrator UPN for delegated setup. Use a Global Administrator for all steps.
        Required with -CreateNew and for EXO/compliance steps.
    .PARAMETER SkipGraph
        Skip all API grants, including Exchange.ManageAsApp.
    .PARAMETER SkipExchangeRbac
        Skip the Exchange Online role group assignment step.
    .PARAMETER SkipComplianceRoles
        Skip all Entra roles, including Global Reader and Security Reader.
    .PARAMETER Force
        Bypass the high-impact ShouldProcess confirmation prompt. Without -Force,
        the cmdlet prompts before any tenant-mutating action (ConfirmImpact='High').
        Use only in scripted scenarios where confirmation is consented out of band
        (CI/CD, deployment scripts that gate on operator approval upstream).
    .EXAMPLE
        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -AdminUpn 'admin@contoso.onmicrosoft.com' -CreateNew

        Creates a new app registration named 'M365-Assess-Reader' with a 2-year
        self-signed certificate, then assigns all required permissions. Prints
        the ClientId and thumbprint for use with Invoke-M365Assessment.
    .EXAMPLE
        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000' -CertificateThumbprint 'ABC123DEF456' -AdminUpn 'admin@contoso.onmicrosoft.com'

        Configures an existing app registration with all required permissions.
    .EXAMPLE
        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000' -MultiTenantApp -AdminUpn 'admin@contoso.onmicrosoft.com' -AssessorName 'Point Solutions Security' -LeastPrivilege

        Customer-run setup for an assessor's multi-tenant app. Adds the app to
        this tenant as an enterprise application and grants the read
        permissions. Nothing is exchanged except the Client ID.
    .EXAMPLE
        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -AdminUpn 'admin@contoso.onmicrosoft.com' -CreateNew -CertificatePath '.\assessor.cer' -AssessorName 'Point Solutions Security' -LeastPrivilege

        Customer-run setup for an outside assessor. Creates the app
        'Point Solutions Security - M365 Security Assessment' with the assessor's
        public key, assigns the read permissions, and prints the Tenant ID and
        Client ID to send back, plus the steps to remove all access later.
    .EXAMPLE
        Grant-M365AssessConsent -TenantId 'contoso.onmicrosoft.com' -ClientId '00000000-0000-0000-0000-000000000000' -CertificateThumbprint 'ABC123DEF456' -AdminUpn 'admin@contoso.onmicrosoft.com' -SkipExchangeRbac -SkipComplianceRoles

        API grants only. -AdminUpn is still needed to add permissions: without it
        the cmdlet connects as the app itself, and an app that can only read cannot grant
        itself new Graph permissions (403 Authorization_RequestDenied).
    .NOTES
        Required modules: Install-Module M365-Assess brings the Microsoft Graph
        modules this cmdlet uses (Authentication and Applications). The Exchange role group step also needs:
            Install-Module ExchangeOnlineManagement -Scope CurrentUser
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'CreateNew')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'CreateNew',
        Justification = 'Used implicitly via ParameterSetName')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [string]$TenantId,

        [Parameter()]
        [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
        [string]$M365Environment = 'commercial',

        [Parameter(ParameterSetName = 'CreateNew')]
        [switch]$CreateNew,

        [Parameter(ParameterSetName = 'Existing', Mandatory)]
        [string]$ClientId,

        [Parameter()]
        [string]$AppDisplayName = 'M365-Assess-Reader',

        [Parameter(ParameterSetName = 'Existing')]
        [string]$CertificateThumbprint,

        [Parameter(ParameterSetName = 'CreateNew')]
        [ValidateRange(1, 10)]
        [int]$CertificateExpiryYears = 2,

        [Parameter(ParameterSetName = 'CreateNew')]
        [ValidateNotNullOrEmpty()]
        [string]$CertificatePath,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$AssessorName,

        [Parameter(ParameterSetName = 'Existing')]
        [switch]$MultiTenantApp,

        [Parameter()]
        [switch]$LeastPrivilege,

        [Parameter()]
        [string]$AdminUpn,

        [Parameter()]
        [switch]$SkipGraph,

        [Parameter()]
        [switch]$SkipExchangeRbac,

        [Parameter()]
        [switch]$SkipComplianceRoles,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [string]$ProfileName
    )

    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Version Latest

    if ($TenantId.Trim() -in @('common', 'organizations', 'consumers', '')) {
        throw 'Specify a single customer tenant GUID or domain for consent.'
    }

    # Assessor branding: name the app after the assessing organization unless
    # the caller chose a name, and record ownership + removal in the app's Notes.
    if ($AssessorName -and -not $PSBoundParameters.ContainsKey('AppDisplayName')) {
        $AppDisplayName = "$AssessorName - M365 Security Assessment"
    }
    $appNotes = if ($AssessorName) {
        "Microsoft 365 security assessment access for $AssessorName, created $((Get-Date).ToString('yyyy-MM-dd')) with M365-Assess. To remove all access, delete this app registration."
    }
    else {
        "Microsoft 365 security assessment access, created $((Get-Date).ToString('yyyy-MM-dd')) with M365-Assess. To remove all access, delete this app registration."
    }

    $servicePermissions = @(Get-RequiredServicePermission -Government:($M365Environment -in 'gcchigh', 'dod'))

    # -LeastPrivilege drops the write-capable Exchange role group.
    $writeCapableExoRoleGroups   = @('Compliance Management')
    $complianceRolesToAssign = @($script:RequiredComplianceRoles)
    $exoRoleGroupsToAssign = @($script:RequiredExoRoleGroups | Where-Object {
        -not $LeastPrivilege -or $_.RoleGroup -notin $writeCapableExoRoleGroups
    })

    # E2 #791: high-impact ShouldProcess gate. The cmdlet mutates tenant config
    # (app registration, API permissions, admin consent, role memberships).
    # ConfirmImpact='High' triggers a confirmation prompt at default
    # $ConfirmPreference; -Force bypasses for scripted use.
    if (-not $LeastPrivilege -and -not $SkipExchangeRbac) {
        Write-Warning 'Full setup includes the write-capable Exchange Compliance Management role group, for the audit log searches. Use -LeastPrivilege to omit it.'
    }
    if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    if (-not $Force -and -not $WhatIfPreference) {
        $shouldProcessTarget = "tenant '$TenantId'"
        $shouldProcessAction = if ($PSCmdlet.ParameterSetName -eq 'CreateNew') {
            "Create app registration '$AppDisplayName' and grant M365-Assess permissions"
        } elseif ($MultiTenantApp) {
            "Add the assessor's multi-tenant app (ClientId '$ClientId') to this tenant and grant M365-Assess permissions"
        } else {
            "Configure existing app registration (ClientId '$ClientId') with M365-Assess permissions"
        }
        if (-not $PSCmdlet.ShouldProcess($shouldProcessTarget, $shouldProcessAction)) {
            Write-Host "  Cancelled by user. No tenant changes were made." -ForegroundColor Yellow
            return
        }
    }

    # ==================================================================
    # INTERNAL HELPERS (private to function scope)
    # ==================================================================

    function Write-Banner {
        param([string]$Title, [string]$Color = 'Cyan')
        $border = '=' * ($Title.Length + 4)
        Write-Host ''
        Write-Host "  $border"    -ForegroundColor $Color
        Write-Host "  = $Title =" -ForegroundColor $Color
        Write-Host "  $border"    -ForegroundColor $Color
        Write-Host ''
    }

    # Graph SDK 2.x signs in through the WAM broker on Windows and ignores
    # MSAL_ALLOW_WAM. WAM needs a console window handle, so sign-in fails in
    # embedded or windowless terminals ("A window handle must be configured")
    # and its pop-up can open behind other windows. Turn WAM off for the
    # sign-in (browser instead) and put the user's setting back afterwards.
    function Disable-GraphWamLogin {
        if (-not (Get-Command -Name 'Set-MgGraphOption' -ErrorAction SilentlyContinue)) { return $null }
        $previous = $false
        try {
            $current = Get-MgGraphOption -ErrorAction Stop
            if ($current -and $current.PSObject.Properties['EnableWAMForMSGraph']) {
                $previous = -not [bool]$current.EnableWAMForMSGraph
            }
        }
        catch { Write-Verbose "Could not read Graph options: $($_.Exception.Message)" }
        try { Set-MgGraphOption -DisableLoginByWAM $true -ErrorAction Stop }
        catch { Write-Verbose "Could not turn off WAM sign-in: $($_.Exception.Message)" }
        return [PSCustomObject]@{ PreviouslyDisabled = $previous }
    }
    function Restore-GraphWamLogin {
        param([object]$State)
        if (-not $State -or $State.PreviouslyDisabled) { return }
        try { Set-MgGraphOption -DisableLoginByWAM $false -ErrorAction Stop }
        catch { Write-Verbose "Could not restore WAM sign-in: $($_.Exception.Message)" }
    }

    function Write-Step { param([string]$M) Write-Host "`n  > $M" -ForegroundColor Cyan }
    function Write-OK   { param([string]$M) Write-Host "    + $M" -ForegroundColor Green }
    function Write-Skip { param([string]$M) Write-Host "    o $M" -ForegroundColor DarkGray }
    function Write-Warn { param([string]$M) Write-Host "    ! $M" -ForegroundColor Yellow }
    function Write-Fail { param([string]$M) Write-Host "    x $M" -ForegroundColor Magenta }
    function Write-Info { param([string]$M) Write-Host "    . $M" -ForegroundColor White }

    function Resolve-ConsentExchangeCommand {
        param([string]$CommandName, [string]$SessionModule, [string]$Prefix)
        $verb, $noun = $CommandName -split '-', 2
        $name = "$verb-$Prefix$noun"
        $commands = @(Get-Command -Name $name -Module $SessionModule -CommandType Function -ListImported -ErrorAction Stop)
        if ($commands.Count -ne 1) {
            throw "Could not resolve $CommandName in the verified Exchange session."
        }
        return $commands[0]
    }

    function Write-StepSummary {
        param([string]$Label, [object[]]$Results, [string]$ItemField)
        $added    = @($Results | Where-Object { $_.Status -eq 'Added' }).Count
        $present  = @($Results | Where-Object { $_.Status -eq 'AlreadyPresent' }).Count
        $failed   = @($Results | Where-Object { $_.Status -eq 'Failed' }).Count
        $notfound = @($Results | Where-Object { $_.Status -eq 'NotFound' }).Count
        $skipped  = @($Results | Where-Object { $_.Status -eq 'Skipped' }).Count
        $pad      = '-' * [Math]::Max(0, 52 - $Label.Length)

        Write-Host "  -- $Label $pad" -ForegroundColor Cyan
        Write-Host "     Added           : $added"   -ForegroundColor $(if ($added -gt 0) { 'Green' } else { 'DarkGray' })
        Write-Host "     Already present : $present" -ForegroundColor DarkGray
        if ($skipped -gt 0) { Write-Host "     Skipped         : $skipped" -ForegroundColor DarkGray }
        if ($failed -gt 0) {
            Write-Host "     Failed          : $failed" -ForegroundColor Magenta
            $Results | Where-Object { $_.Status -eq 'Failed' } | ForEach-Object { Write-Host "       - $($_.$ItemField)" -ForegroundColor Magenta }
        }
        if ($notfound -gt 0) {
            Write-Host "     Not found       : $notfound" -ForegroundColor Yellow
            $Results | Where-Object { $_.Status -eq 'NotFound' } | ForEach-Object { Write-Host "       - $($_.$ItemField)" -ForegroundColor Yellow }
        }
        $stillAssigned = @($Results | Where-Object { $_.Status -eq 'StillAssigned' })
        if ($stillAssigned.Count -gt 0) {
            Write-Host "     Still assigned  : $($stillAssigned.Count) (write-capable, not requested by this run)" -ForegroundColor Yellow
            $stillAssigned | ForEach-Object { Write-Host "       - $($_.$ItemField)" -ForegroundColor Yellow }
        }
        Write-Host ''
    }

    # ==================================================================
    # BANNER + PRE-FLIGHT
    # ==================================================================

    $bannerTitle = if ($AssessorName) { "$AssessorName - M365 Assessment Access Setup" } else { 'M365 Assessment - Full Permission Configurator' }
    Write-Banner -Title $bannerTitle

    # Assessor-supplied public key: load and check it before any tenant change.
    $assessorCert = $null
    if ($CertificatePath) {
        if (-not (Test-Path -Path $CertificatePath -PathType Leaf)) {
            throw "Certificate file '$CertificatePath' not found. Use the .cer file your assessor sent you."
        }
        try {
            $resolvedCertPath = (Resolve-Path -Path $CertificatePath).Path
            $assessorCert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($resolvedCertPath)
        }
        catch {
            throw "Could not read '$CertificatePath' as a certificate: $($_.Exception.Message). Use the public-key .cer file your assessor sent you."
        }
        if ($assessorCert.NotAfter -le (Get-Date)) {
            throw "The certificate in '$CertificatePath' expired on $($assessorCert.NotAfter.ToString('yyyy-MM-dd')). Ask your assessor for a current one."
        }
        Write-Host "  Assessor certificate : $($assessorCert.Subject)" -ForegroundColor White
        Write-Host "  Thumbprint           : $($assessorCert.Thumbprint)" -ForegroundColor White
        Write-Host "  Expires              : $($assessorCert.NotAfter.ToString('yyyy-MM-dd'))" -ForegroundColor White
        Write-Host ''
    }
    if ($LeastPrivilege) {
        Write-Host '  Least-privilege mode: skipping the Exchange Compliance Management role group.' -ForegroundColor White
        Write-Host ''
    }

    if ($WhatIfPreference) {
        Write-Host '  *** WHATIF MODE - no changes will be made ***' -ForegroundColor Yellow
        Write-Info "Tenant: $TenantId ($M365Environment)"
        if ($ClientId) { Write-Info "Existing Client ID: $ClientId" }
        else { Write-Info "Create an app registration and service principal for $AppDisplayName." }
        if (-not $SkipGraph) {
            Write-Info "Microsoft Graph application permissions: $($script:RequiredGraphPermissions.Count)"
            foreach ($grant in $servicePermissions) { Write-Info "$($grant.Resource) - $($grant.Name)" }
        }
        if (-not $SkipComplianceRoles) { Write-Info "Entra roles: $($complianceRolesToAssign.DisplayName -join ', ')" }
        if (-not $SkipExchangeRbac) { Write-Info "Exchange role groups: $($exoRoleGroupsToAssign.RoleGroup -join ', ')" }
        return
    }

    if (-not $SkipExchangeRbac -and -not $AdminUpn) {
        Write-Host '  Exchange Online RBAC requires a delegated admin session.' -ForegroundColor Yellow
        Write-Host '  Enter the UPN of a Global or Exchange Administrator:' -ForegroundColor White
        Write-Host '  > ' -ForegroundColor Cyan -NoNewline
        $AdminUpn = (Read-Host) ?? ''
        if (-not $AdminUpn.Trim()) {
            Write-Host '  No UPN provided -- skipping Exchange RBAC step.' -ForegroundColor DarkGray
            $SkipExchangeRbac = [switch]$true
        }
        else {
            $AdminUpn = $AdminUpn.Trim()
        }
    }
    # Compliance roles also need AdminUpn for delegated Graph session
    if (-not $SkipComplianceRoles -and -not $AdminUpn) {
        Write-Host '  Compliance role assignment also requires an admin UPN.' -ForegroundColor Yellow
        Write-Host '  Enter the UPN of a Global Administrator (or press ENTER to skip):' -ForegroundColor White
        Write-Host '  > ' -ForegroundColor Cyan -NoNewline
        $AdminUpn = (Read-Host) ?? ''
        if (-not $AdminUpn.Trim()) {
            Write-Host '  No UPN provided -- skipping compliance roles step.' -ForegroundColor DarkGray
            $SkipComplianceRoles = [switch]$true
        }
        else {
            $AdminUpn = $AdminUpn.Trim()
        }
    }
    # With an assessor-supplied public key this machine cannot sign in as the app,
    # so every grant has to run in the administrator's delegated session.
    if ($MultiTenantApp -and -not $AdminUpn) {
        throw '-MultiTenantApp requires -AdminUpn (a Global Administrator UPN). The app lives in another tenant, so setup must run as this tenant''s administrator.'
    }
    if ($assessorCert -and -not $AdminUpn) {
        throw '-CertificatePath requires -AdminUpn (a Global Administrator UPN). This machine does not hold the private key, so setup must run as the administrator.'
    }

    if (-not $AdminUpn -and ($PSCmdlet.ParameterSetName -eq 'CreateNew' -or -not $CertificateThumbprint)) {
        throw 'Supply -AdminUpn for delegated setup. An existing app can only sign in by itself with -CertificateThumbprint.'
    }

    # ==================================================================
    # STEP 1 - MODULE VALIDATION
    # ==================================================================

    Write-Step 'Validating required PowerShell modules...'

    $moduleChecks = @(
        @{ Name = 'Microsoft.Graph.Authentication';       Required = $true }
        @{ Name = 'Microsoft.Graph.Applications';         Required = $true }
        @{ Name = 'ExchangeOnlineManagement';             Required = (-not $SkipExchangeRbac) }
    )

    $missingModules = @()
    foreach ($m in $moduleChecks) {
        if (-not $m.Required) { Write-Skip "$($m.Name) - step skipped, not checked"; continue }
        if (Get-Module -ListAvailable -Name $m.Name) {
            Write-OK $m.Name
        }
        else {
            Write-Fail "$($m.Name) - NOT INSTALLED"
            Write-Info "Fix: Install-Module $($m.Name) -Scope CurrentUser"
            $missingModules += $m.Name
        }
    }

    if ($missingModules.Count -gt 0) {
        throw "Missing required modules: $($missingModules -join ', '). Install them and re-run."
    }

    # ==================================================================
    # STEP 1b - CONNECT ONCE FOR APP CREATION AND GRANTS
    # ==================================================================

    $graphEnvironment = switch ($M365Environment) {
        'gcchigh' { 'USGov' }
        'dod'     { 'USGovDoD' }
        default   { 'Global' }
    }
    # Request elevated delegated scopes only for the selected operations.
    # None of these setup write scopes is granted to the assessment app.
    $setupScopes = @(
        if ($PSCmdlet.ParameterSetName -eq 'CreateNew' -or $MultiTenantApp) { 'Application.ReadWrite.All' }
        else { 'Application.Read.All' }
        if (-not $SkipGraph) { 'AppRoleAssignment.ReadWrite.All' }
        if (-not $SkipComplianceRoles) { 'RoleManagement.ReadWrite.Directory' }
    )
    $bootstrapCreated = $false
    $cert = $null
    $cerPath = $null

    if ($PSCmdlet.ParameterSetName -eq 'Existing' -and -not $MultiTenantApp) {
        if ($CertificateThumbprint) {
            $cert = Get-Item "Cert:\CurrentUser\My\$CertificateThumbprint" -ErrorAction SilentlyContinue
            if (-not $cert) {
                throw "Certificate '$CertificateThumbprint' not found in Cert:\CurrentUser\My."
            }
            Write-OK "Certificate: $($cert.Subject)  [Expires: $($cert.NotAfter.ToString('yyyy-MM-dd'))]"
        }
        else {
            Write-Step 'Delegated repair: the administrator does not need the app certificate.'
        }
    }

    # Do not persist the elevated setup sign-in in the current user's cache.
    # Every exit after a successful connection goes through the same cleanup.
    $graphConnected = $false
    try {
        if ($AdminUpn) {
            Write-Step "Connecting to Microsoft Graph (delegated as $AdminUpn)..."
            $prevWam = $env:MSAL_ALLOW_WAM
            $env:MSAL_ALLOW_WAM = '0'
            $wamState = Disable-GraphWamLogin
            try {
                Connect-MgGraph -TenantId $TenantId -Environment $graphEnvironment -ContextScope Process -Scopes $setupScopes -NoWelcome -ErrorAction Stop
            }
            catch {
                throw "Delegated Graph connection failed: $($_.Exception.Message). Use a Global Administrator for full setup."
            }
            finally {
                $env:MSAL_ALLOW_WAM = $prevWam
                Restore-GraphWamLogin -State $wamState
            }
        }
        else {
            Write-Step 'Connecting to Microsoft Graph (app-only, certificate)...'
            Write-Info 'App-only sessions may lack permission to grant roles. Use -AdminUpn for full setup.'
            Connect-MgGraph -TenantId $TenantId -Environment $graphEnvironment -ContextScope Process -ClientId $ClientId -CertificateThumbprint $CertificateThumbprint -NoWelcome -ErrorAction Stop
        }
        $graphConnected = $true
        $ctx = Get-MgContext -ErrorAction Stop
        $resolvedTenantId = if ($ctx -and $ctx.PSObject.Properties['TenantId']) { [string]$ctx.TenantId }
        $graphTenant = $resolvedTenantId -as [guid]
        if (-not $graphTenant -or $graphTenant -eq [guid]::Empty) {
            throw 'Could not verify the Graph tenant ID. No setup changes were made.'
        }
        $requestedTenant = $TenantId -as [guid]
        if ($requestedTenant -and $requestedTenant -ne $graphTenant) {
            throw 'Graph sign-in does not match the requested tenant. No setup changes were made.'
        }
        Write-OK "Graph tenant: $resolvedTenantId"
        if ($AdminUpn) { Write-OK "Connected (delegated) as: $($ctx.Account)" }

        if ($PSCmdlet.ParameterSetName -eq 'CreateNew') {
            Write-Step "Bootstrapping new app registration '$AppDisplayName'..."
            # --- Check for duplicate app name ---
            $escapedName = $AppDisplayName.Replace("'", "''")
            $existingApps = @(Get-MgApplication -Filter "displayName eq '$escapedName'" -ErrorAction Stop)
            if ($existingApps.Count -gt 0) {
                $existingId = $existingApps[0].AppId
                throw "An app named '$AppDisplayName' already exists (AppId: $existingId). " +
                      "Use -ClientId '$existingId' -AdminUpn <admin UPN> to configure " +
                      'the existing app, or choose a different -AppDisplayName.'
            }

            if ($assessorCert) {
                # --- Use the assessor's public key; no private key is created here ---
                $cert = $assessorCert
                $certSubject = $cert.Subject
                $CertificateThumbprint = $cert.Thumbprint
                Write-Step 'Using the assessor-supplied certificate (public key only)...'
                Write-OK "Certificate: $certSubject"
                Write-OK "Thumbprint: $CertificateThumbprint"
                Write-OK "Expires: $($cert.NotAfter.ToString('yyyy-MM-dd'))"
            }
            else {
                # --- Generate self-signed certificate ---
                Write-Step "Generating self-signed certificate (CN=M365-Assess-$TenantId, $CertificateExpiryYears yr)..."
                $certSubject = "CN=M365-Assess-$TenantId"
                $certParams = @{
                    Subject            = $certSubject
                    CertStoreLocation  = 'Cert:\CurrentUser\My'
                    KeyExportPolicy    = 'Exportable'
                    KeySpec            = 'Signature'
                    KeyLength          = 2048
                    KeyAlgorithm       = 'RSA'
                    HashAlgorithm      = 'SHA256'
                    NotAfter           = (Get-Date).AddYears($CertificateExpiryYears)
                }
                $cert = New-SelfSignedCertificate @certParams
                $CertificateThumbprint = $cert.Thumbprint
                Write-OK "Certificate created: $certSubject"
                Write-OK "Thumbprint: $CertificateThumbprint"
                Write-OK "Expires: $($cert.NotAfter.ToString('yyyy-MM-dd'))"

                # --- Export public key (.cer) for portability ---
                $cerPath = Join-Path (Get-Location) "M365-Assess-$TenantId.cer"
                Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT | Out-Null
                Write-OK "Public key exported: $cerPath"
            }

            # --- Create app registration with certificate ---
            Write-Step "Creating app registration '$AppDisplayName'..."
            $keyCredential = @{
                Type          = 'AsymmetricX509Cert'
                Usage         = 'Verify'
                Key           = $cert.RawData
                DisplayName   = $certSubject
                StartDateTime = $cert.NotBefore.ToUniversalTime().ToString('o')
                EndDateTime   = $cert.NotAfter.ToUniversalTime().ToString('o')
            }

            if ($PSCmdlet.ShouldProcess($AppDisplayName, 'Create new app registration')) {
                $newApp = New-MgApplication -DisplayName $AppDisplayName -SignInAudience 'AzureADMyOrg' -Notes $appNotes -KeyCredentials @($keyCredential) -ErrorAction Stop
                $ClientId = $newApp.AppId
                Write-OK "App created: $AppDisplayName"
                Write-OK "Application (client) ID: $ClientId"
                Write-OK "Object ID: $($newApp.Id)"
            }
            else { return }

            # --- Create service principal ---
            Write-Step 'Creating service principal...'
            if ($PSCmdlet.ShouldProcess($AppDisplayName, 'Create service principal')) {
                $newSp = New-MgServicePrincipal -AppId $ClientId -ErrorAction Stop
                Write-OK "Service principal created (ObjectId: $($newSp.Id))"
            }
            else { return }

            # --- Wait for AAD replication ---
            # This delay is necessary for Azure AD to replicate the new app
            # registration and service principal across all directory partitions.
            Write-Info 'Waiting 10 seconds for Azure AD replication...'
            Start-Sleep -Seconds 10

            $bootstrapCreated = $true
        }

        # STEP 2 - RESOLVE THE APPLICATION AND SERVICE PRINCIPAL
        # Resolve app and SP (works with either auth type)
        Write-Step 'Resolving App Registration and Service Principal...'

        $spCreated = $false
        if ($MultiTenantApp) {
            # The app registration lives in the assessor's tenant; only its service
            # principal (enterprise application) exists here.
            $sp = Get-MgServicePrincipal -Filter "appId eq '$ClientId'" -ErrorAction Stop | Select-Object -First 1
            if (-not $sp) {
                if ($PSCmdlet.ShouldProcess($ClientId, 'Add the multi-tenant app to this tenant (create its enterprise application)')) {
                    try {
                        $sp = New-MgServicePrincipal -AppId $ClientId -Notes $appNotes -ErrorAction Stop
                    }
                    catch {
                        throw "Could not add app '$ClientId' to this tenant: $($_.Exception.Message). Check the Client ID with your assessor; the app must be multi-tenant."
                    }
                    $spCreated = $true
                    Write-OK "Enterprise application created (ObjectId: $($sp.Id))"
                    Write-Info 'Waiting 10 seconds for directory replication...'
                    Start-Sleep -Seconds 10
                }
                else {
                    Write-Warn 'Enterprise application creation declined. No grants applied.'
                    return
                }
            }
            $app = [PSCustomObject]@{ DisplayName = $sp.DisplayName; AppId = $sp.AppId; Id = $null }
            Write-OK "App       : $($sp.DisplayName)"
            Write-OK "AppId     : $($sp.AppId)"
            Write-OK "SP Object : $($sp.Id)"
            if ($sp.PSObject.Properties['AppOwnerOrganizationId'] -and $sp.AppOwnerOrganizationId) {
                Write-OK "Publisher : tenant $($sp.AppOwnerOrganizationId)"
            }
        }
        else {
            $app = Get-MgApplication -Filter "appId eq '$ClientId'" -ErrorAction Stop
            if (-not $app) {
                throw "No application found with ClientId '$ClientId'. If the app belongs to your assessor's tenant, add -MultiTenantApp."
            }
            $sp = Get-MgServicePrincipal -Filter "appId eq '$ClientId'" -ErrorAction Stop
            if (-not $sp)  { throw "Service principal not found for appId '$ClientId'." }

            Write-OK "App       : $($app.DisplayName)"
            Write-OK "AppId     : $($app.AppId)"
            Write-OK "SP Object : $($sp.Id)"
        }

        if (-not $sp.Id -or [string]$sp.AppId -ne $ClientId) {
            throw 'The service principal did not match the requested application. No permissions were granted.'
        }
        $spDisplayName = $app.DisplayName

        # ==================================================================
        # STEP 3 - APPLICATION PERMISSIONS AND ADMIN CONSENT
        # ==================================================================

        $graphResults = [System.Collections.Generic.List[PSCustomObject]]::new()
        $serviceResults = [System.Collections.Generic.List[PSCustomObject]]::new()

        if ($SkipGraph) {
            Write-Step 'Microsoft Graph, Exchange and Purview API grants skipped (-SkipGraph)'
        }
        else {
            # A role assignment is identified by BOTH the resource SP's tenant object
            # ID and the app role ID. In GCC High and DoD two Exchange APIs use the same role name.
            $resources = @(
                @{ Resource = 'Microsoft Graph'; AppId = '00000003-0000-0000-c000-000000000000'; Permissions = $script:RequiredGraphPermissions; Results = $graphResults }
                foreach ($grant in $servicePermissions) {
                    @{ Resource = $grant.Resource; AppId = $grant.AppId; Permissions = @($grant); Results = $serviceResults }
                }
            )
            $assignmentError = $null
            try {
                $existing = @(Get-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $sp.Id -All -ErrorAction Stop)
            }
            catch {
                $assignmentError = "Could not read existing grants: $($_.Exception.Message)"
            }

            foreach ($resource in $resources) {
                Write-Step "Checking application permissions on $($resource.Resource)..."
                $lookupError = $assignmentError
                if (-not $lookupError) {
                    try {
                        $api = Get-MgServicePrincipal -Filter "appId eq '$($resource.AppId)'" -Property Id,AppRoles -ErrorAction Stop
                        if (-not $api -or -not $api.Id -or -not $api.AppRoles) { throw 'Resource or app role catalog unavailable in this tenant.' }
                        $existingIds = @($existing | Where-Object { $_.ResourceId -eq $api.Id } | ForEach-Object { [string]$_.AppRoleId })
                    }
                    catch { $lookupError = $_.Exception.Message }
                }
                foreach ($perm in $resource.Permissions) {
                    $name = $perm.Name
                    $label = "$($resource.Resource) / $name"
                    $result = [PSCustomObject]@{
                        Permission = $name; Resource = $resource.Resource; Label = $label
                        Sections = $perm.Sections; Status = 'Skipped'; Error = $null
                    }
                    $resource.Results.Add($result)
                    if ($lookupError) {
                        $result.Status = 'Failed'
                        $result.Error = $lookupError
                        Write-Fail "$label - $lookupError"
                        continue
                    }
                    $roles = @($api.AppRoles | Where-Object {
                        $_.Value -eq $name -and $_.IsEnabled -and $_.AllowedMemberTypes -contains 'Application' -and
                        $_.Id -and (-not $perm.ContainsKey('RoleId') -or [string]$_.Id -eq $perm.RoleId)
                    })
                    if ($roles.Count -ne 1) {
                        $result.Status = 'NotFound'
                        $result.Error = "Expected one enabled application permission. Found $($roles.Count)."
                        Write-Fail "$label - $($result.Error)"
                    }
                    elseif ($existingIds -contains [string]$roles[0].Id) {
                        $result.Status = 'AlreadyPresent'
                        Write-Skip "$label - already granted"
                    }
                    elseif ($PSCmdlet.ShouldProcess($spDisplayName, "Grant $label")) {
                        try {
                            $roleBody = @{ PrincipalId = $sp.Id; ResourceId = $api.Id; AppRoleId = $roles[0].Id }
                            New-MgServicePrincipalAppRoleAssignment -ServicePrincipalId $sp.Id -BodyParameter $roleBody -ErrorAction Stop | Out-Null
                            $result.Status = 'Added'
                            Write-OK "$label  [$($perm.Sections)]"
                        }
                        catch {
                            $result.Status = 'Failed'
                            $result.Error = $_.Exception.Message
                            Write-Fail "$label - $($result.Error)"
                        }
                    }
                }
            }
        }

        # ==================================================================
        # STEP 4 - PURVIEW / COMPLIANCE ENTRA DIRECTORY ROLES
        #
        # Uses the same delegated Graph session from Step 2 -- no
        # reconnection needed. If running app-only (no AdminUpn), this
        # step is skipped.
        # ==================================================================

        $complianceResults = [System.Collections.Generic.List[PSCustomObject]]::new()

        if ($SkipComplianceRoles) {
            Write-Step 'Compliance directory roles - SKIPPED (-SkipComplianceRoles specified)'
        }
        elseif (-not $AdminUpn) {
            Write-Warn 'Compliance directory role assignment requires -AdminUpn (delegated Graph connection).'
            Write-Warn 'Skipping compliance roles step. Re-run with -AdminUpn to complete this step.'
            foreach ($roleDef in $complianceRolesToAssign) {
                $complianceResults.Add([PSCustomObject]@{ Role = $roleDef.DisplayName; Status = 'Skipped'; Sections = $roleDef.Sections })
            }
        }
        else {
            # Reuses the delegated Graph session from Step 2 -- no reconnection needed
            Write-Step "Assigning Entra ID directory roles for compliance/security access ($($complianceRolesToAssign.Count) roles)..."

            $roleError = $null
            try { $assigned = @(Get-AssessmentTenantRoleId -PrincipalId $sp.Id) }
            catch { $roleError = "Could not read Entra assignments: $($_.Exception.Message)" }

            foreach ($roleDef in $complianceRolesToAssign) {
                $roleName = $roleDef.DisplayName
                $result = [PSCustomObject]@{ Role = $roleName; Status = 'Skipped'; Sections = $roleDef.Sections; Error = $null }
                $complianceResults.Add($result)
                if ($roleError) {
                    $result.Status = 'Failed'
                    $result.Error = $roleError
                    Write-Fail "$roleName - $roleError"
                }
                elseif ($assigned -contains $roleDef.TemplateId) {
                    Write-Skip "$roleName - already assigned"
                    $result.Status = 'AlreadyPresent'
                }
                elseif ($PSCmdlet.ShouldProcess($spDisplayName, "Assign tenant-wide Entra role: $roleName")) {
                    # Built-in role definition IDs are stable across tenants. Unified
                    # RBAC does not require a separate directoryRole activation.
                    $body = @{
                        principalId = $sp.Id
                        roleDefinitionId = $roleDef.TemplateId
                        directoryScopeId = '/'
                    }
                    try {
                        Invoke-MgGraphRequest -Method POST -Uri '/v1.0/roleManagement/directory/roleAssignments' -Body ($body | ConvertTo-Json) -ContentType 'application/json' -ErrorAction Stop | Out-Null
                        Write-OK "$roleName  [$($roleDef.Sections)]"
                        $result.Status = 'Added'
                    }
                    catch {
                        $result.Status = 'Failed'
                        $result.Error = $_.Exception.Message
                        Write-Fail "$roleName - $($result.Error)"
                    }
                }
            }

            # Setup never removes access. An app set up earlier can still hold a
            # role that this run left out, so say so.
            if (-not $roleError) {
                foreach ($role in $script:WriteCapableDirectoryRoles) {
                    if ($role.DisplayName -in $complianceRolesToAssign.DisplayName -or $assigned -notcontains $role.TemplateId) { continue }
                    Write-Warn "$($role.DisplayName) is still assigned to $spDisplayName, although this run did not request it. $($role.Reason)"
                    Write-Warn "To remove it: Entra admin center > Entra ID > Roles & admins > $($role.DisplayName) > Assignments."
                    $complianceResults.Add([PSCustomObject]@{ Role = $role.DisplayName; Status = 'StillAssigned'; Sections = ''; Error = $null })
                }
            }
        }
    }
    finally {
        if ($graphConnected) {
            try { Disconnect-MgGraph -ErrorAction Stop | Out-Null }
            catch { Write-Warn "Graph sign-out failed. Close this PowerShell session. $($_.Exception.Message)" }
        }
    }

    # ==================================================================
    # STEP 5 - EXCHANGE ONLINE RBAC ROLE GROUPS (delegated -- platform
    #          requirement)
    #
    # Add-RoleGroupMember is not available in app-only EXO sessions.
    # A delegated admin credential is required for this step only.
    #
    # Role groups used:
    #   "View-Only Organization Management" -- the correct cloud-only
    #     EXO group that covers mailboxes, recipients, transport config,
    #     and EOP/Defender policies.
    #     ("View-Only Recipients" and "View-Only Configuration" are
    #      on-prem/hybrid only.)
    #   "Compliance Management" -- audit log searches. Write-capable, so
    #     -LeastPrivilege leaves it out.
    # ==================================================================

    $exoResults = [System.Collections.Generic.List[PSCustomObject]]::new()

    if ($SkipExchangeRbac) {
        Write-Step 'Exchange Online RBAC - SKIPPED (-SkipExchangeRbac specified)'
    }
    else {
        Write-Step "Connecting to Exchange Online (delegated as $AdminUpn)..."
        Write-Info 'Note: Add-RoleGroupMember requires a delegated session -- this is a platform constraint.'

        # A unique prefix isolates these commands and cleanup from existing
        # Exchange and Security & Compliance sessions in the same process.
        $exoPrefix = 'Assess' + [guid]::NewGuid().ToString('N').Substring(0, 12)
        $exoConnected = $false
        try {
            $exoParams = @{ UserPrincipalName = $AdminUpn; Prefix = $exoPrefix; ShowBanner = $false; ErrorAction = 'Stop' }
            if ($M365Environment -eq 'gcchigh') { $exoParams.ExchangeEnvironmentName = 'O365USGovGCCHigh' }
            if ($M365Environment -eq 'dod') { $exoParams.ExchangeEnvironmentName = 'O365USGovDoD' }
            $exoCmd = Get-Command -Name 'Connect-ExchangeOnline' -ErrorAction Stop
            if ($exoCmd.Parameters.ContainsKey('DisableWAM')) { $exoParams['DisableWAM'] = $true }
            if (-not (Get-Command -Name 'Disconnect-ExchangeOnline' -ErrorAction Stop).Parameters.ContainsKey('ModulePrefix')) {
                throw 'Update ExchangeOnlineManagement to a version supporting per-session sign-out (-ModulePrefix).'
            }
            Connect-ExchangeOnline @exoParams
            $exoConnected = $true
            $connections = @(Get-ConnectionInformation -ModulePrefix $exoPrefix -ErrorAction Stop)
            if ($connections.Count -ne 1) { throw 'Expected exactly one Exchange session for this setup.' }
            $connection = $connections[0]
            if ($connection.State -ne 'Connected' -or $connection.IsEopSession -ne $false -or
                $connection.ModulePrefix -ne $exoPrefix -or -not $connection.ModuleName) {
                throw 'Could not identify an active Exchange Online module for this setup.'
            }
            if (($connection.TenantID -as [guid]) -ne $graphTenant) {
                throw 'Exchange Online sign-in does not match the verified Graph tenant. Sign in to the same customer tenant.'
            }
            $module = (Split-Path -Path $connection.ModuleName -Leaf) -replace '\.(psm1|psd1)$', ''
            if (-not $module) { throw 'The Exchange Online module name was empty.' }
            $session = @{ SessionModule = $module; Prefix = $exoPrefix }
            Write-OK "Verified Exchange Online tenant: $resolvedTenantId"

            # A nonexistent -Identity can return every service principal.
            # Only a successful read without a matching registration permits creation.
            $getPrincipal = Resolve-ConsentExchangeCommand -CommandName 'Get-ServicePrincipal' @session
            $matchesForApp = @(& $getPrincipal -ErrorAction Stop | Where-Object {
                $_ -and ([string]$_.ObjectId -eq $sp.Id -or [string]$_.AppId -eq $ClientId)
            })
            $registered = $false
            if ($matchesForApp.Count) {
                if ($matchesForApp.Count -ne 1 -or [string]$matchesForApp[0].ObjectId -ne $sp.Id -or
                    [string]$matchesForApp[0].AppId -ne $ClientId) {
                    throw 'The Exchange service principal does not uniquely match both the application and Entra object IDs.'
                }
                Write-Skip 'Exchange service principal - already registered'
                $registered = $true
            }
            elseif ($PSCmdlet.ShouldProcess($spDisplayName, 'Register Exchange Online service principal')) {
                $newPrincipal = Resolve-ConsentExchangeCommand -CommandName 'New-ServicePrincipal' @session
                & $newPrincipal -AppId $ClientId -ObjectId $sp.Id -DisplayName $spDisplayName -ErrorAction Stop | Out-Null
                Write-OK "Exchange service principal registered (ObjectId: $($sp.Id))"
                $registered = $true
            }
            else { Write-Warn 'Exchange registration declined. No role group changes made.' }

            foreach ($entry in $exoRoleGroupsToAssign) {
                $rg = $entry.RoleGroup
                $result = [PSCustomObject]@{ RoleGroup = $rg; Status = 'Skipped'; Sections = $entry.Sections; Error = $null }
                $exoResults.Add($result)
                if (-not $registered) { continue }

                try {
                    $getMembers = Resolve-ConsentExchangeCommand -CommandName 'Get-RoleGroupMember' @session
                    $memberKeys = foreach ($m in @(& $getMembers -Identity $rg -ResultSize Unlimited -ErrorAction Stop)) {
                        foreach ($prop in 'ExternalDirectoryObjectId', 'ObjectId', 'Identity') {
                            if ($m.PSObject.Properties[$prop] -and $m.$prop) { [string]$m.$prop }
                        }
                    }
                    if (@($memberKeys) -contains [string]$sp.Id) {
                        Write-Skip "$rg - already a member"
                        $result.Status = 'AlreadyPresent'
                        continue
                    }
                    if ($PSCmdlet.ShouldProcess($rg, "Add '$spDisplayName'")) {
                        $addMember = Resolve-ConsentExchangeCommand -CommandName 'Add-RoleGroupMember' @session
                        try {
                            & $addMember -Identity $rg -Member $sp.Id -ErrorAction Stop | Out-Null
                            Write-OK "$rg  [$($entry.Sections)]"
                            $result.Status = 'Added'
                        }
                        catch {
                            if ($_.Exception.Message -notmatch 'already a member') { throw }
                            Write-Skip "$rg - already a member (confirmed via error)"
                            $result.Status = 'AlreadyPresent'
                        }
                    }
                }
                catch {
                    $result.Status = 'Failed'
                    $result.Error = $_.Exception.Message
                    Write-Fail "$rg - $($result.Error)"
                }
            }
        }
        catch {
            $exoError = $_.Exception.Message
            Write-Fail "Exchange Online RBAC failed: $exoError"
            foreach ($entry in $exoRoleGroupsToAssign) {
                $exoResults.Add([PSCustomObject]@{ RoleGroup = $entry.RoleGroup; Status = 'Failed'; Sections = $entry.Sections; Error = $exoError })
            }
        }
        finally {
            if ($exoConnected) {
                try { Disconnect-ExchangeOnline -ModulePrefix $exoPrefix -Confirm:$false -ErrorAction Stop }
                catch { Write-Warn "Exchange sign-out failed. Close this PowerShell session. $($_.Exception.Message)" }
            }
        }
    }

    # ==================================================================
    # FINAL SUMMARY
    # ==================================================================

    Write-Banner -Title 'Configuration Summary'

    Write-Host "  App Registration : $($app.DisplayName)" -ForegroundColor White
    Write-Host "  AppId            : $($app.AppId)"        -ForegroundColor White
    Write-Host "  Tenant           : $TenantId"            -ForegroundColor White
    Write-Host ''

    if (-not $SkipGraph)           { Write-StepSummary -Label 'Microsoft Graph API Permissions'      -Results $graphResults      -ItemField 'Permission' }
    if (-not $SkipGraph)           { Write-StepSummary -Label 'Exchange and Purview API Permissions' -Results $serviceResults    -ItemField 'Label'      }
    if (-not $SkipComplianceRoles) { Write-StepSummary -Label 'Entra ID Compliance / Security Roles' -Results $complianceResults -ItemField 'Role'       }
    if (-not $SkipExchangeRbac)    { Write-StepSummary -Label 'Exchange Online RBAC Role Groups'     -Results $exoResults        -ItemField 'RoleGroup'  }

    $allResults = @($graphResults) + @($serviceResults) + @($complianceResults) + @($exoResults)
    $totalFailed = @($allResults | Where-Object { $_.Status -in 'Failed', 'NotFound' }).Count
    $skippedSteps = @(
        if ($SkipGraph) { 'API grants' }
        if ($SkipComplianceRoles) { 'Entra roles' }
        if ($SkipExchangeRbac) { 'Exchange role groups' }
    )
    $declined = @($allResults | Where-Object { $_.Status -eq 'Skipped' }).Count
    if ($skippedSteps.Count) { Write-Warn "Not checked: $($skippedSteps -join ', ')." }
    if ($declined) { Write-Warn "Skipped $declined individual grant(s)." }
    if ($totalFailed -gt 0) {
        $configurationStatus = 'Failed'
        Write-Fail "Setup incomplete. $totalFailed grant(s) failed or could not be resolved."
    }
    elseif ($skippedSteps.Count -or $declined) {
        $configurationStatus = 'Partial'
        Write-Warn 'Partial setup. Verify the skipped permissions before running the assessment.'
    }
    else {
        $configurationStatus = 'Configured'
        Write-OK 'All selected grants are configured. Reconnect after changes propagate to verify access at preflight.'
    }
    if ($configurationStatus -ne 'Configured') {
        $multi = if ($MultiTenantApp) { ' -MultiTenantApp' } else { '' }
        $cloud = if ($M365Environment -ne 'commercial') { " -M365Environment $M365Environment" } else { '' }
        $mode = if ($LeastPrivilege) { ' -LeastPrivilege' } else { '' }
        Write-Info 'To complete setup, review the gaps and rerun for the same app with an administrator. Existing grants are preserved.'
        Write-Info "Grant-M365AssessConsent -TenantId '$resolvedTenantId' -ClientId '$ClientId'$multi$cloud -AdminUpn '<admin UPN>'$mode"
    }

    if ($bootstrapCreated -and $assessorCert) {
        Write-Host ''
        if ($configurationStatus -eq 'Configured') { Write-Banner -Title 'Send These Details to Your Assessor' -Color 'Green' }
        else { Write-Banner -Title 'App details for setup review' -Color 'Yellow' }
        Write-Host "  App Display Name         : $AppDisplayName"          -ForegroundColor Green
        Write-Host "  Tenant ID                : $resolvedTenantId"        -ForegroundColor Green
        Write-Host "  Application (Client) ID  : $ClientId"               -ForegroundColor Green
        Write-Host "  Certificate Thumbprint   : $CertificateThumbprint"  -ForegroundColor White
        Write-Host "  Certificate Expires      : $($cert.NotAfter.ToString('yyyy-MM-dd'))" -ForegroundColor White
        Write-Host ''
        Write-Host '  None of these values is a secret. The private key stays with your assessor.' -ForegroundColor DarkGray
        Write-Host ''
    }
    elseif ($bootstrapCreated) {
        Write-Host ''
        Write-Banner -Title 'New App Registration Details'
        Write-Host "  App Display Name         : $AppDisplayName"          -ForegroundColor Green
        Write-Host "  Application (Client) ID  : $ClientId"               -ForegroundColor Green
        Write-Host "  Certificate Thumbprint   : $CertificateThumbprint"  -ForegroundColor Green
        Write-Host "  Certificate Subject      : CN=M365-Assess-$TenantId" -ForegroundColor White
        Write-Host "  Certificate Expires      : $($cert.NotAfter.ToString('yyyy-MM-dd'))" -ForegroundColor White
        Write-Host "  Public Key Exported      : $cerPath"                -ForegroundColor White
        Write-Host ''
        Write-Host '  Run the assessment with:' -ForegroundColor Cyan
        Write-Host ''
        Write-Host "    Invoke-M365Assessment -TenantId '$TenantId'" -ForegroundColor Yellow
        Write-Host ''
        Write-Host '  Credentials are saved automatically and will be used by the assessment.' -ForegroundColor DarkGray
        Write-Host ''
    }

    if ($MultiTenantApp -and -not $WhatIfPreference) {
        Write-Host ''
        if ($configurationStatus -eq 'Configured') { Write-Banner -Title 'Send These Details to Your Assessor' -Color 'Green' }
        else { Write-Banner -Title 'App details for setup review' -Color 'Yellow' }
        Write-Host "  Enterprise Application   : $spDisplayName"    -ForegroundColor Green
        Write-Host "  Tenant ID                : $resolvedTenantId" -ForegroundColor Green
        Write-Host ''
        Write-Banner -Title 'How to Remove This Access' -Color 'Cyan'
        Write-Host '  Deleting the enterprise application ends all access at once: its API permissions' -ForegroundColor White
        Write-Host '  and directory roles go with it, and it can no longer sign in to this tenant.' -ForegroundColor White
        Write-Host ''
        Write-Host "  Entra admin center > Entra ID > Enterprise apps > '$spDisplayName' > Properties > Delete" -ForegroundColor Yellow
        Write-Host ''
        Write-Host '  Or in PowerShell:' -ForegroundColor White
        Write-Host "    Connect-MgGraph -TenantId '$resolvedTenantId' -Environment $graphEnvironment -Scopes 'Application.ReadWrite.All'" -ForegroundColor Yellow
        Write-Host "    Remove-MgServicePrincipal -ServicePrincipalId '$($sp.Id)'" -ForegroundColor Yellow
        Write-Host ''
    }

    if ($bootstrapCreated -and -not $WhatIfPreference) {
        $appObjectId = if ($app) { $app.Id } else { '<object ID>' }
        Write-Banner -Title 'How to Remove This Access' -Color 'Cyan'
        Write-Host '  Deleting the app registration ends all access at once: its API permissions,' -ForegroundColor White
        Write-Host '  directory roles and certificate go with it, and nothing can sign in as it.' -ForegroundColor White
        Write-Host ''
        Write-Host "  Entra admin center > Entra ID > App registrations > '$AppDisplayName' > Delete" -ForegroundColor Yellow
        Write-Host '  (then Deleted applications > Permanently delete, to skip the 30-day recycle bin)' -ForegroundColor DarkGray
        Write-Host ''
        Write-Host '  Or in PowerShell:' -ForegroundColor White
        Write-Host "    Connect-MgGraph -TenantId '$resolvedTenantId' -Environment $graphEnvironment -Scopes 'Application.ReadWrite.All'" -ForegroundColor Yellow
        Write-Host "    Remove-MgApplication -ApplicationId '$appObjectId'" -ForegroundColor Yellow
        Write-Host ''
    }

    # ------------------------------------------------------------------
    # Save credentials to connection profile
    # ------------------------------------------------------------------
    # Skipped with an assessor-supplied key: this machine cannot sign in as the app.
    if ($ClientId -and $CertificateThumbprint -and -not $assessorCert -and -not $WhatIfPreference) {
        $profileHelper = Join-Path $PSScriptRoot 'Save-M365ConnectionProfile.ps1'
        if (Test-Path -Path $profileHelper) {
            . $profileHelper

            # Derive tenant prefix for naming
            $tenantPrefix = if ($TenantId -match '^([^.]+)\.onmicrosoft\.(com|us)$') {
                $Matches[1]
            }
            elseif ($TenantId -match '^([^.]+)\.') {
                $Matches[1]
            }
            else {
                $TenantId
            }

            # Check for existing profile matching this TenantId -- update it instead of creating a duplicate
            $existingProfiles = @(Get-M365ConnectionProfile -ErrorAction SilentlyContinue)
            $existingMatch = $existingProfiles | Where-Object { $_.TenantId -eq $TenantId } | Select-Object -First 1

            $resolvedProfileName = if ($ProfileName) {
                $ProfileName
            }
            elseif ($existingMatch) {
                $existingMatch.Name
            }
            else {
                "$tenantPrefix-AppReg"
            }

            $appName = if ($AppDisplayName) { $AppDisplayName }
                       elseif ($app) { $app.DisplayName }
                       else { '' }

            $profileParams = @{
                ProfileName           = $resolvedProfileName
                TenantId              = $TenantId
                M365Environment       = $M365Environment
                AuthMethod            = 'Certificate'
                ClientId              = $ClientId
                CertificateThumbprint = $CertificateThumbprint
                AppName               = $appName
            }
            if ($AdminUpn) { $profileParams['UserPrincipalName'] = $AdminUpn }

            $verb = if ($existingMatch) { 'Updated' } else { 'Created' }
            Set-M365ConnectionProfile @profileParams
            Write-Info "$verb profile '$resolvedProfileName' -- use: Invoke-M365Assessment -ConnectionProfile '$resolvedProfileName'"
        }
    }

    Write-Host ''

    # ------------------------------------------------------------------
    # Return structured output
    # ------------------------------------------------------------------
    [PSCustomObject]@{
        ClientId              = $ClientId
        CertificateThumbprint = $CertificateThumbprint
        AppDisplayName        = $spDisplayName
        TenantId              = $TenantId
        ResolvedTenantId      = $resolvedTenantId
        M365Environment       = $M365Environment
        LeastPrivilege        = [bool]$LeastPrivilege
        BootstrapCreated      = $bootstrapCreated
        MultiTenantApp        = [bool]$MultiTenantApp
        ServicePrincipalCreated = $spCreated
        ConfigurationStatus   = $configurationStatus
        SkippedSteps          = $skippedSteps
        ServicePermissions    = $serviceResults
        GraphPermissions      = $graphResults
        ComplianceRoles       = $complianceResults
        ExoRoleGroups         = $exoResults
        TotalFailed           = $totalFailed
    }
}
