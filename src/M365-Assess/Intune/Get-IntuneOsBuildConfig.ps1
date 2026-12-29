<#
.SYNOPSIS
    Finds managed Windows devices that no longer receive security updates.
.DESCRIPTION
    Compares the OS build of every Windows device in Intune with the end of
    servicing dates in controls/windows-servicing.json. Home and Pro, Enterprise
    and Education, and LTSC releases end on different dates, so the edition of
    each device decides which date applies. When Intune does not return the
    edition, a device counts as out of support only if every edition of its
    release has ended.

    Requires an active Microsoft Graph connection with
    DeviceManagementManagedDevices.Read.All permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.PARAMETER AsOf
    Date to compare with. Defaults to today.
.EXAMPLE
    PS> .\Intune\Get-IntuneOsBuildConfig.ps1

    Displays how many managed Windows devices are past end of servicing.
.EXAMPLE
    PS> .\Intune\Get-IntuneOsBuildConfig.ps1 -OutputPath '.\intune-windows-builds.csv'

    Exports the result to CSV.
.NOTES
    Author:  Daren9m
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [datetime]$AsOf = (Get-Date)
)
. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')

$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath '../Common/SecurityConfigHelper.ps1')

$ctx = Initialize-SecurityConfig
$settings = $ctx.Settings

$settingName = 'Windows Devices Past End of Servicing'
$soonDays = 90
$recentDays = 30

$servicing = Get-Content -Raw -Path (Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'controls/windows-servicing.json') | ConvertFrom-Json
$releases = @{}
foreach ($release in $servicing.releases) { $releases[[int]$release.build] = $release }
$newestBuild = ($servicing.releases.build | Measure-Object -Maximum).Maximum
$oldestWindows11 = 22000

function Get-WindowsServicingState {
    # Returns the release name, the date servicing ends for this edition, and the state of the device.
    param([string]$OsVersion, [string]$Edition)
    $build = if ($OsVersion -match '^10\.0\.(\d{5})') { [int]$Matches[1] } else { 0 }
    $release = $releases[$build]
    if (-not $build -or (-not $release -and $build -ge $oldestWindows11)) {
        # Insider builds, releases newer than the table, and versions Intune did not report.
        return [PSCustomObject]@{ Release = "build $(if ($build) { $build } else { 'not reported' })"; Ends = ''; State = 'Unknown' }
    }
    if (-not $release) { return [PSCustomObject]@{ Release = "Windows 10 build $build"; Ends = ''; State = 'Ended' } }

    $ends = switch -Regex ($Edition) {
        '^(EnterpriseS|EnterpriseSN|IoTEnterpriseS)' { if ($release.PSObject.Properties['ltsc']) { $release.ltsc } else { $release.enterprise }; break }
        '^(Enterprise|Education|IoTEnterprise|ServerRdsh)' { $release.enterprise; break }
        '^(Pro|Core|Home|Business|Cloud)' { $release.homePro; break }
        default { @($release.homePro, $release.enterprise, $(if ($release.PSObject.Properties['ltsc']) { $release.ltsc })) | Where-Object { $_ } | Sort-Object | Select-Object -Last 1 }
    }
    $end = [datetime]$ends
    $state = if ($end -lt $AsOf.Date) { 'Ended' } elseif ($end -lt $AsOf.Date.AddDays($soonDays)) { 'Ends soon' } else { 'Supported' }
    # Without the edition, an earlier date for another edition may already have passed.
    if (-not $Edition -and $state -ne 'Ended' -and [datetime]$release.homePro -lt $AsOf.Date) { $state = 'Edition needed' }
    return [PSCustomObject]@{ Release = $release.name; Ends = $ends; State = $state }
}

try {
    Write-Verbose 'Checking managed Windows devices against end of servicing dates...'
    $fields = 'id,deviceName,operatingSystem,osVersion,userPrincipalName,lastSyncDateTime'
    $devices = $null
    # Only beta returns the edition (skuFamily). Without it the check still works, with less certainty.
    foreach ($uri in "/beta/deviceManagement/managedDevices?`$select=$fields,skuFamily", "/v1.0/deviceManagement/managedDevices?`$select=$fields") {
        try {
            $quiet = if ($uri -like '/beta/*') { 'SilentlyContinue' } else { 'Continue' }
            $response = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $uri -ErrorAction Stop -WarningAction $quiet
            $devices = @($response['value'] | Where-Object { $_ -and $_['operatingSystem'] -eq 'Windows' })
            break
        }
        catch {
            if ($uri -like '/v1.0/*') { throw }
            Write-Verbose "beta managed devices not readable, trying v1.0: $_"
        }
    }

    $rows = @(foreach ($device in $devices) {
        $servicingState = Get-WindowsServicingState -OsVersion $device['osVersion'] -Edition $device['skuFamily']
        [PSCustomObject]@{
            Device   = [string]$device['deviceName']
            User     = [string]$device['userPrincipalName']
            Build    = [string]$device['osVersion']
            Edition  = [string]$device['skuFamily']
            Release  = $servicingState.Release
            Ends     = $servicingState.Ends
            State    = $servicingState.State
            LastSync = if ($device['lastSyncDateTime']) { ([datetime]$device['lastSyncDateTime']).ToUniversalTime().ToString('yyyy-MM-dd') } else { '' }
        }
    })
    $ended = @($rows | Where-Object { $_.State -eq 'Ended' })
    $soon = @($rows | Where-Object { $_.State -eq 'Ends soon' })
    $needEdition = @($rows | Where-Object { $_.State -eq 'Edition needed' })
    $unknown = @($rows | Where-Object { $_.State -eq 'Unknown' })
    $recentCutoff = $AsOf.AddDays(-$recentDays).ToString('yyyy-MM-dd')

    $byRelease = { param($List) @($List | Group-Object Release | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) on $($_.Name)" }) -join ', ' }
    $parts = @(
        if ($rows.Count -eq 0) { 'No Windows devices are managed by Intune' }
        elseif ($ended.Count) {
            "$($ended.Count) of $($rows.Count) Windows device(s) run a release that no longer gets security updates: $(& $byRelease $ended)"
            "$(@($ended | Where-Object { $_.LastSync -ge $recentCutoff }).Count) of them synced in the last $recentDays days"
        }
        else { "None of $($rows.Count) Windows device(s) is known to be past end of servicing" }
        if ($soon.Count) { "$($soon.Count) reach the end within $soonDays days: $(& $byRelease $soon)" }
        if ($needEdition.Count) { "$($needEdition.Count) are past the end for Home and Pro, but their edition was not reported: $(& $byRelease $needEdition)" }
        if ($unknown.Count) { "$($unknown.Count) could not be matched to a release" }
    )
    $limits = @(
        if ($ended.Count -and @($ended | Where-Object { $_.Release -like 'Windows 10*' }).Count) { 'Intune does not show whether a Windows 10 device has Extended Security Updates.' }
        "Dates come from the Microsoft lifecycle pages as of $($servicing.reviewed)."
        if (($AsOf - [datetime]$servicing.reviewed).TotalDays -gt 365) { "The table is over a year old and may miss releases after build $newestBuild." }
    )
    $settingParams = @{
        Category           = 'Windows Updates'
        Setting            = $settingName
        CurrentValue       = $parts -join '. '
        RecommendedValue   = 'Every managed Windows device runs a release that still gets security updates'
        Status             = $(if ($rows.Count -eq 0) { 'NotApplicable' } elseif ($ended.Count) { 'Fail' } elseif ($soon.Count -or $needEdition.Count -or $unknown.Count) { 'Warning' } else { 'Pass' })
        CheckId            = 'INTUNE-OSBUILD-001'
        Remediation        = 'Intune admin center > Devices > By platform > Windows > Manage updates > Windows updates > Feature updates > Create profile: choose a supported release and assign it to the listed devices. Replace devices that cannot run Windows 11. Retire records of devices that no longer sync.'
        Evidence           = [PSCustomObject]@{ Devices = @($ended) + @($soon) + @($needEdition) + @($unknown); Checked = $rows.Count; Reviewed = $servicing.reviewed }
        EvidenceSource     = '/beta/deviceManagement/managedDevices'
        CollectionMethod   = 'Direct'
        PermissionRequired = 'DeviceManagementManagedDevices.Read.All'
        Limitations        = $limits -join ' '
    }
    Add-Setting @settingParams
}
catch {
    $gapParams = @{
        Source             = 'Intune managed devices'
        Reason             = "$_"
        CheckId            = 'INTUNE-OSBUILD-001'
        Category           = 'Windows Updates'
        SettingName        = @{ 'INTUNE-OSBUILD-001' = $settingName }
        PermissionRequired = 'DeviceManagementManagedDevices.Read.All'
    }
    Register-EvidenceGap @gapParams
    if ($_.Exception.Message -notmatch '403|Forbidden|Authorization') { Write-Warning "Could not check Windows releases on managed devices: $_" }
}

Export-SecurityConfigReport -Settings $settings -OutputPath $OutputPath -ServiceLabel 'Intune Windows Builds'
