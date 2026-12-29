<#
.SYNOPSIS
    Tells an Intune check whether the tenant has devices that a missing policy is about.
.DESCRIPTION
    A tenant that manages only Windows devices needs no compliance policy for
    phones. The checks that look for a policy use this to tell "nothing to
    protect" from "not protected" (#1469).
#>

function Get-EnrolledPlatformCount {
    <#
    .SYNOPSIS
        Counts the devices enrolled in Intune per platform.
    .DESCRIPTION
        Throws when the counts cannot be read or were not returned.
    .EXAMPLE
        (Get-EnrolledPlatformCount).Windows
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $overview = Invoke-SafeGraphRequest -Method GET -Uri '/beta/deviceManagement/managedDeviceOverview' -ErrorAction Stop
    $summary = if ($overview) { $overview['deviceOperatingSystemSummary'] }
    if (-not $summary) { throw 'deviceOperatingSystemSummary was not returned' }
    # beta splits Android by how the device is managed, so every property of a platform counts.
    $sum = {
        param([string]$Pattern)
        $total = 0
        foreach ($name in @($summary.Keys)) { if ($name -match $Pattern -and $null -ne $summary[$name]) { $total += [int]$summary[$name] } }
        $total
    }
    [PSCustomObject]@{
        Windows = & $sum '^(windows|configMgr)'
        iOS     = & $sum '^ios'
        Android = & $sum '^(android|aosp)'
        macOS   = & $sum '^macOS'
        Unknown = & $sum '^unknown'
    }
}

function Resolve-MissingPolicyResult {
    <#
    .SYNOPSIS
        Changes the Fail of a check that found no policy to NotApplicable when no device
        of that platform is enrolled.
    .DESCRIPTION
        Any other status stays as it is. Fail also stays when devices are enrolled,
        when a device has an unknown platform, and when the devices could not be read.
        The device counts are added as evidence.
    .PARAMETER Setting
        The parameters for Add-Setting.
    .PARAMETER Platform
        The platform the policy is for.
    .EXAMPLE
        $settingParams = Resolve-MissingPolicyResult -Setting $settingParams -Platform Windows
        Add-Setting @settingParams
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][hashtable]$Setting,
        [Parameter(Mandatory)][ValidateSet('Windows', 'iOS', 'Android')][string]$Platform
    )

    $result = $Setting.Clone()
    if ($result.Status -ne 'Fail') { return $result }
    try { $devices = Get-EnrolledPlatformCount }
    catch {
        Write-Verbose "Could not read the enrolled devices: $_"
        $result.CurrentValue = "$($result.CurrentValue) (not checked: whether $Platform devices are enrolled)"
        return $result
    }
    $result.Evidence = [PSCustomObject]@{ EnrolledDevices = $devices }
    if ($devices.$Platform -eq 0 -and $devices.Unknown -eq 0) {
        $result.Status = 'NotApplicable'
        $result.CurrentValue = "No $Platform devices are enrolled in Intune"
        $result.Remediation = "No action needed while no $Platform devices are enrolled. Devices that are not in Intune are not covered by this check."
    }
    return $result
}
