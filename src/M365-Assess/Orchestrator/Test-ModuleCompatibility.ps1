function Test-ExoRuntimeSupported {
    # EXO 3.10.0+ targets the runtime shipped with PowerShell 7.6.
    return $PSVersionTable.PSVersion -ge [version]'7.6'
}

function Get-CompatibleExoModule {
    <#
    .SYNOPSIS
        Returns the newest installed ExchangeOnlineManagement version that is
        compatible with the Graph SDK in the same session, or $null.
    .DESCRIPTION
        Selects the newest installed stable EXO release at or above the tested
        3.10.1 baseline. Graph must authenticate before EXO is imported.
    .EXAMPLE
        $exo = Get-CompatibleExoModule
        if ($exo) { Import-Module ExchangeOnlineManagement -RequiredVersion $exo.Version }
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param()

    Get-Module -Name ExchangeOnlineManagement -ListAvailable -ErrorAction SilentlyContinue |
        Where-Object { $_.Version -ge [version]'3.10.1' -and -not $_.PrivateData.PSData.Prerelease } |
        Sort-Object -Property Version -Descending |
        Select-Object -First 1
}

function Write-ModuleIssueBanner {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Title)

    $border = [string]::new([char]0x2550, 58)
    $side = [char]0x2551
    Write-Host "  $([char]0x2554)$border$([char]0x2557)" -ForegroundColor Magenta
    Write-Host "  $side  $($Title.PadRight($border.Length - 2))$side" -ForegroundColor Magenta
    Write-Host "  $([char]0x255A)$border$([char]0x255D)" -ForegroundColor Magenta
}

function New-ModuleRepair {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Returns an object and changes nothing')]
    param(
        [Parameter(Mandatory)][string]$Module,
        [Parameter(Mandatory)][ValidateSet('Required', 'Recommended')][string]$Severity,
        [Parameter(Mandatory)][string]$Description
    )
    # The versions that a repair may install, in one place. ImportExcel and ExchangeOnlineManagement
    # are the versions that the tests use. The others stay within the major version that was tested,
    # because the Graph modules must match each other and get a release almost every month.
    $allowed = @{
        'Microsoft.Graph.Authentication' = [ordered]@{ MinimumVersion = '2.25.0'; MaximumVersion = '2.999.999' }
        'ExchangeOnlineManagement'       = [ordered]@{ RequiredVersion = '3.10.1' }
        'MicrosoftPowerBIMgmt'           = [ordered]@{ MaximumVersion = '1.999.999' }
        'MicrosoftTeams'                 = [ordered]@{ MaximumVersion = '7.999.999' }
        'ImportExcel'                    = [ordered]@{ RequiredVersion = '7.8.10' }
    }
    $versions = $allowed[$Module]
    $version = @($versions.Keys | ForEach-Object { "-$_ $($versions[$_])" }) -join ' '
    [PSCustomObject]@{
        Module      = $Module
        Issue       = 'Not installed'
        Severity    = $Severity
        Tier        = 'Install'
        Versions    = $versions
        InstallCmd  = "Install-Module -Name $Module $version -Scope CurrentUser -Force"
        Description = $Description
    }
}

function Install-RepairModule {
    [CmdletBinding()]
    param([Parameter(Mandatory)][PSCustomObject]$Action)
    $installParams = @{ Name = $Action.Module; Scope = 'CurrentUser'; Force = $true; ErrorAction = 'Stop' }
    foreach ($name in $Action.Versions.Keys) { $installParams[$name] = $Action.Versions[$name] }
    Install-Module @installParams
}

function Test-ModuleCompatibility {
    [CmdletBinding()]
    param(
        [string[]]$Section,
        [hashtable]$SectionServiceMap,
        [switch]$NonInteractive,
        [switch]$SkipDLP,
        [switch]$CheckOnly
    )

    $repairActions = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Determine which modules the selected sections actually require (BEFORE checking modules)
    $needsGraph   = $false
    $needsExo     = $false
    $needsPowerBI = $false
    $needsTeams   = $false
    foreach ($s in $Section) {
        $svcList = $sectionServiceMap[$s]
        if ($svcList -contains 'Graph')                                    { $needsGraph = $true }
        if ($svcList -contains 'ExchangeOnline' -or (-not $SkipDLP -and $svcList -contains 'Purview')) { $needsExo = $true }
        if ($s -eq 'PowerBI')                                               { $needsPowerBI = $true }
        if ($svcList -contains 'Teams')                                     { $needsTeams = $true }
    }

    # Detect installed module versions

    $exoCompatible = Get-CompatibleExoModule
    $graphModule = Get-Module -Name Microsoft.Graph.Authentication -ListAvailable -ErrorAction SilentlyContinue |
        Sort-Object -Property Version -Descending | Select-Object -First 1

    if ($needsExo) {
        $needsGraph = $true # Authenticate Graph before loading EXO identity assemblies.
        if (-not (Test-ExoRuntimeSupported)) {
            Write-Error 'ExchangeOnlineManagement 3.10.1+ requires PowerShell 7.6+. Start pwsh 7.6 or newer; no downgrade will be installed.'
            return
        }
        $loadedExo = Get-Module -Name ExchangeOnlineManagement
        if ($loadedExo -and ($loadedExo.Version -lt [version]'3.10.1' -or -not (Get-Command Get-MgContext -ErrorAction SilentlyContinue) -or -not (Get-MgContext))) {
            Write-Error 'Start a fresh pwsh session: EXO must be 3.10.1+ and Graph must authenticate before EXO loads.'
            return
        }
        if ($exoCompatible) {
            Write-AssessmentLog -Level INFO -Message "ExchangeOnlineManagement session selects $($exoCompatible.Version); Graph authenticates first" -Section 'Setup'
        }
    }

    # Required modules -- fatal if missing
    if ($needsGraph -and -not $graphModule) {
        $repairActions.Add((New-ModuleRepair -Module 'Microsoft.Graph.Authentication' -Severity Required -Description 'Microsoft.Graph.Authentication -- not installed'))
    }
    if ($needsExo -and -not $exoCompatible) {
        $repairActions.Add((New-ModuleRepair -Module 'ExchangeOnlineManagement' -Severity Required -Description 'ExchangeOnlineManagement 3.10.1+ required'))
    }

    # Recommended modules -- core assessment features, default-install
    if (-not $CheckOnly -and $needsPowerBI -and -not (Get-Module -Name MicrosoftPowerBIMgmt -ListAvailable -ErrorAction SilentlyContinue)) {
        $repairActions.Add((New-ModuleRepair -Module 'MicrosoftPowerBIMgmt' -Severity Recommended -Description 'MicrosoftPowerBIMgmt -- enables Power BI security checks'))
    }

    # MicrosoftTeams -- Teams external access, meeting and messaging policies have no
    # Graph API. Declining keeps the section; those checks report not evaluated.
    if ($needsTeams -and -not (Get-Module -Name MicrosoftTeams -ListAvailable -ErrorAction SilentlyContinue)) {
        $repairActions.Add((New-ModuleRepair -Module 'MicrosoftTeams' -Severity Recommended -Description 'MicrosoftTeams -- enables Teams external access, meeting and messaging policy checks'))
    }

    # ImportExcel -- needed for XLSX compliance matrix export
    if (-not $CheckOnly -and -not (Get-Module -Name ImportExcel -ListAvailable -ErrorAction SilentlyContinue)) {
        $repairActions.Add((New-ModuleRepair -Module 'ImportExcel' -Severity Recommended -Description 'ImportExcel -- enables XLSX compliance matrix export'))
    }

    # --- No issues? Continue ---
    if ($repairActions.Count -eq 0) {
        Write-AssessmentLog -Level INFO -Message 'Module compatibility check passed' -Section 'Setup'
    }
    else {
        # --- Present summary ---
        Write-Host ''
        Write-ModuleIssueBanner -Title 'Module Issues Detected'
        foreach ($action in $repairActions) {
            if ($action.Severity -eq 'Required') {
                Write-Host "    $([char]0x2717) $($action.Description)" -ForegroundColor Red
            }
            else {
                Write-Host "    $([char]0x26A0) $($action.Description)" -ForegroundColor Yellow
            }
        }
        Write-Host ''

        $requiredIssues = @($repairActions | Where-Object { $_.Severity -eq 'Required' })
        $recommendedIssues = @($repairActions | Where-Object { $_.Severity -eq 'Recommended' })

        # A preflight must not install software, prompt to repair modules,
        # or remove services from the requested scope.
        if ($CheckOnly) {
            foreach ($action in $repairActions) {
                Write-AssessmentLog -Level WARN -Message "$($action.Description). Fix: $($action.InstallCmd)" -Section Setup
            }
            if ($requiredIssues.Count) { throw "Preflight requires: $($requiredIssues.Module -join ', '). See the setup log for install commands." }
            return @{ Passed = $true; Section = $Section }
        }
        if ($NonInteractive -or -not [Environment]::UserInteractive) {
            # --- Headless: log and exit/skip ---
            if ($requiredIssues.Count -gt 0) {
                foreach ($action in $requiredIssues) {
                    Write-AssessmentLog -Level ERROR -Message "Module issue: $($action.Description). Fix: $($action.InstallCmd)"
                }
                Write-Host '  Known compatible combo: PowerShell 7.6+ / Graph first / EXO 3.10.1+' -ForegroundColor DarkGray
                Write-Host ''
                Write-Error "Required modules are missing or incompatible. See assessment log for install commands."
                return
            }
            # Never download code during an unattended run, which holds tenant
            # credentials (#1435). Leave out what depends on the module instead.
            foreach ($action in $recommendedIssues) {
                $effect = 'The checks that need it are not evaluated.'
                if ($action.Module -eq 'MicrosoftPowerBIMgmt') {
                    $Section = @($Section | Where-Object { $_ -ne 'PowerBI' })
                    $effect = 'The PowerBI section is skipped.'
                }
                elseif ($action.Module -eq 'ImportExcel') { $effect = 'The XLSX workbook is not created.' }
                Write-AssessmentLog -Level WARN -Message "$($action.Description). $effect Fix: $($action.InstallCmd)" -Section Setup
                Write-Warning "$($action.Module) is not installed. $effect"
            }
        }
        else {
            # --- Interactive: offer repairs ---
            $failedRepairs = [System.Collections.Generic.List[PSCustomObject]]::new()

            # Step 1: Install missing modules
            $installActions = @($repairActions | Where-Object { $_.Tier -eq 'Install' -and $_.Severity -eq 'Required' })
            if ($installActions.Count -gt 0) {
                $response = Read-Host '  Install missing modules to CurrentUser scope? [Y/n]'
                if ($response -match '^[Yy]?$') {
                    foreach ($action in $installActions) {
                        try {
                            Write-Host "    Installing $($action.Module)..." -ForegroundColor Cyan
                            Install-RepairModule -Action $action
                            Write-Host "    $([char]0x2713) $($action.Module) installed" -ForegroundColor Green
                        }
                        catch {
                            Write-Host "    $([char]0x2717) $($action.Module) failed: $_" -ForegroundColor Red
                            $failedRepairs.Add($action)
                        }
                    }
                }
            }

            # Recommended modules -- prompt individually with [Y/n] default
            $recInstallActions = @($repairActions | Where-Object { $_.Tier -eq 'Install' -and $_.Severity -eq 'Recommended' })
            if ($recInstallActions.Count -gt 0) {
                $skippedNames = ($recInstallActions | ForEach-Object { $_.Module }) -join ', '
                $response = Read-Host "  Install recommended modules? ($skippedNames) [Y/n]"
                if ($response -match '^[Yy]?$') {
                    foreach ($action in $recInstallActions) {
                        try {
                            Write-Host "    Installing $($action.Module)..." -ForegroundColor Cyan
                            Install-RepairModule -Action $action
                            Write-Host "    $([char]0x2713) $($action.Module) installed" -ForegroundColor Green
                        }
                        catch {
                            Write-Host "    $([char]0x2717) $($action.Module) install failed: $_" -ForegroundColor Red
                        }
                    }
                }
                else {
                    # User declined -- skip affected sections/features
                    foreach ($action in $recInstallActions) {
                        if ($action.Module -eq 'MicrosoftPowerBIMgmt') {
                            $Section = @($Section | Where-Object { $_ -ne 'PowerBI' })
                            Write-AssessmentLog -Level WARN -Message "Recommended module declined: $($action.Description). Section skipped."
                        }
                        elseif ($action.Module -eq 'ImportExcel') {
                            Write-AssessmentLog -Level WARN -Message "Recommended module declined: $($action.Description). XLSX export will be skipped."
                        }
                    }
                }
            }

            # Step 2: Re-validate after repairs
            Write-Host ''
            Write-Host '  Re-validating module compatibility...' -ForegroundColor Cyan

            # Re-detect modules

            $exoCompatible = Get-CompatibleExoModule
            $graphModule = Get-Module -Name Microsoft.Graph.Authentication -ListAvailable -ErrorAction SilentlyContinue |
                Sort-Object -Property Version -Descending | Select-Object -First 1

            $stillBroken = @()
            if ($needsGraph -and -not $graphModule) {
                $stillBroken += @($repairActions | Where-Object Module -eq 'Microsoft.Graph.Authentication')[0].InstallCmd
            }
            if ($needsExo -and -not $exoCompatible) {
                # Covers both "not installed at all" and "only MSAL-conflicting
                # versions installed" — the fix is the same side-by-side install.
                $stillBroken += @($repairActions | Where-Object Module -eq 'ExchangeOnlineManagement')[0].InstallCmd
            }
            if ($stillBroken.Count -gt 0) {
                Write-Host ''
                Write-ModuleIssueBanner -Title 'Unable to resolve all module issues'
                Write-Host '    Manual steps needed:' -ForegroundColor Red
                foreach ($cmd in $stillBroken) {
                    Write-Host "    $([char]0x2022) $cmd" -ForegroundColor Red
                }
                Write-Host ''
                Write-Host '  Run these commands and try again.' -ForegroundColor DarkGray
                Write-Host '  Known compatible combo: PowerShell 7.6+ / Graph first / EXO 3.10.1+' -ForegroundColor DarkGray
                Write-Host ''
                Write-AssessmentLog -Level ERROR -Message "Module repair incomplete: $($stillBroken -join '; ')"
                Write-Error "Required modules are still missing or incompatible. See above for manual steps."
                return
            }

            Write-Host "  $([char]0x2713) All module issues resolved" -ForegroundColor Green

            # Show installed module versions
            $versionTable = @()
            $modChecks = @('Microsoft.Graph.Authentication', 'ExchangeOnlineManagement', 'MicrosoftPowerBIMgmt', 'MicrosoftTeams', 'ImportExcel')
            foreach ($modName in $modChecks) {
                # Report the supported release selected for this session.
                $mod = if ($modName -eq 'ExchangeOnlineManagement') {
                    Get-CompatibleExoModule
                } else {
                    Get-Module -Name $modName -ListAvailable -ErrorAction SilentlyContinue |
                        Sort-Object -Property Version -Descending | Select-Object -First 1
                }
                $versionTable += [PSCustomObject]@{
                    Module  = $modName
                    Version = if ($mod) { $mod.Version.ToString() } else { '(not installed)' }
                }
            }
            $versionTable | Format-Table -AutoSize | Out-String | ForEach-Object { Write-Host $_.TrimEnd() }
            Write-Host ''
        }
    }

    return @{ Passed = $true; Section = $Section }
}
