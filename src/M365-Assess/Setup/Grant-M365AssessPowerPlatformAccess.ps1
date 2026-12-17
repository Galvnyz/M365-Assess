function Grant-M365AssessPowerPlatformAccess {
    <#
    .SYNOPSIS
        SETUP CMDLET (tenant-mutating). Registers the assessment app as a Power
        Platform management app so the PowerPlatform section can read the admin API.
    .DESCRIPTION
        WARNING -- This is a SETUP cmdlet, not an assessment cmdlet. It changes
        tenant configuration: it registers an existing Entra ID app registration as a
        Power Platform management app (New-PowerAppManagementApp). ConfirmImpact is
        High; the cmdlet prompts for confirmation by default. Use -Force to bypass
        the prompt when confirmation was given out of band.

        The Power Platform admin (BAP) API accepts a service principal only after
        this one-time registration. Until then, Invoke-M365Assessment reports the
        Power Platform checks as not evaluated. The registration grants the app the
        Power Platform administrator API surface; the assessment only reads it.

        Steps:
          1. Checks for the Microsoft.PowerApps.Administration.PowerShell module
             (installs it for the current user with -InstallModule).
          2. Signs in with Add-PowerAppsAccount (interactive; use a Power Platform
             administrator or Global Administrator account).
          3. Skips the change if the app is already registered.
          4. Registers the app with New-PowerAppManagementApp and verifies it.

        Run it in a new PowerShell session: the Power Apps module ships its own
        sign-in libraries, which can clash with a Microsoft Graph session already
        loaded in the same process.
    .PARAMETER ClientId
        Application (client) ID of the assessment app registration, the same value
        passed to Invoke-M365Assessment -ClientId.
    .PARAMETER M365Environment
        Cloud: commercial (default), gcc, gcchigh or dod.
    .PARAMETER InstallModule
        Install Microsoft.PowerApps.Administration.PowerShell for the current user
        when it is missing, instead of stopping with the install command.
    .PARAMETER Force
        Bypass the high-impact confirmation prompt.
    .EXAMPLE
        PS> Grant-M365AssessPowerPlatformAccess -ClientId '00000000-0000-0000-0000-000000000000'

        Signs in as a Power Platform administrator and registers the app.
    .EXAMPLE
        PS> Grant-M365AssessPowerPlatformAccess -ClientId $appId -M365Environment gcchigh -InstallModule -Force

        Installs the Power Apps admin module if needed and registers the app in GCC High without prompting.
    .OUTPUTS
        PSCustomObject with ClientId, Environment, Status (Registered, AlreadyRegistered, NotConfirmed) and Detail.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$')]
        [string]$ClientId,

        [Parameter()]
        [ValidateSet('commercial', 'gcc', 'gcchigh', 'dod')]
        [string]$M365Environment = 'commercial',

        [Parameter()]
        [switch]$InstallModule,

        [Parameter()]
        [switch]$Force
    )

    $moduleName = 'Microsoft.PowerApps.Administration.PowerShell'
    $endpoint = switch ($M365Environment) {
        'gcc'     { 'usgov' }
        'gcchigh' { 'usgovhigh' }
        'dod'     { 'dod' }
        default   { 'prod' }
    }

    if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) {
        $ConfirmPreference = 'None'
    }
    $target = "App $ClientId in the Power Platform tenant ($M365Environment)"
    if (-not $PSCmdlet.ShouldProcess($target, 'Register as a Power Platform management app (New-PowerAppManagementApp)')) {
        return [PSCustomObject]@{ ClientId = $ClientId; Environment = $M365Environment; Status = 'NotConfirmed'; Detail = 'Declined at the confirmation prompt, or -WhatIf' }
    }

    # ─── 1. Module ───────────────────────────────────────────────
    if (-not (Get-Module -Name $moduleName -ListAvailable -ErrorAction SilentlyContinue)) {
        if (-not $InstallModule) {
            throw "The $moduleName module is not installed. Install it with: Install-Module -Name $moduleName -Scope CurrentUser   (or re-run with -InstallModule)."
        }
        Write-Host "  > Installing $moduleName for the current user..." -ForegroundColor Cyan
        Install-Module -Name $moduleName -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
    }
    Import-Module -Name $moduleName -ErrorAction Stop -WarningAction SilentlyContinue

    # ─── 2. Sign in ──────────────────────────────────────────────
    Write-Host "  > Signing in to Power Platform ($endpoint). Use a Power Platform administrator account." -ForegroundColor Cyan
    Add-PowerAppsAccount -Endpoint $endpoint -ErrorAction Stop | Out-Null

    # ─── 3. Already registered? ──────────────────────────────────
    $existing = $null
    try {
        $existing = Get-PowerAppManagementApp -ApplicationId $ClientId -ErrorAction Stop
    }
    catch {
        Write-Verbose "Lookup of existing management app failed: $($_.Exception.Message)"
    }
    if ($existing -and ($existing.applicationId -eq $ClientId -or $existing.ApplicationId -eq $ClientId -or ($existing.Internal -and $existing.Internal.applicationId -eq $ClientId))) {
        Write-Host "    + App $ClientId is already a Power Platform management app." -ForegroundColor Green
        return [PSCustomObject]@{ ClientId = $ClientId; Environment = $M365Environment; Status = 'AlreadyRegistered'; Detail = 'No change made' }
    }

    # ─── 4. Register and verify ──────────────────────────────────
    $result = New-PowerAppManagementApp -ApplicationId $ClientId -ErrorAction Stop
    if ($result -and $result.PSObject.Properties['Code'] -and [int]$result.Code -ge 400) {
        throw "New-PowerAppManagementApp failed (HTTP $($result.Code)): $($result.Error.message)"
    }

    $verified = $null
    try { $verified = Get-PowerAppManagementApp -ApplicationId $ClientId -ErrorAction Stop } catch { $verified = $null }
    $detail = if ($verified) { 'Registered and verified' } else { 'Registered; verification lookup returned nothing yet (it can take a few minutes to appear)' }
    Write-Host "    + App $ClientId registered as a Power Platform management app." -ForegroundColor Green
    Write-Host '    . Run Invoke-M365Assessment with -ClientId and -CertificateThumbprint (or -ClientSecret) to evaluate the Power Platform checks.' -ForegroundColor White

    [PSCustomObject]@{ ClientId = $ClientId; Environment = $M365Environment; Status = 'Registered'; Detail = $detail }
}
