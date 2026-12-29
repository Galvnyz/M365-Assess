<#
.SYNOPSIS
    Lists the compliance settings that Intune checks and how many devices fail each one.
.DESCRIPTION
    Queries Microsoft Graph for the device counts that Intune keeps per compliance
    setting. When most devices are not compliant, one setting is often the cause, and
    this list shows which. Read-only.

    A device that fails two settings is counted in both rows, so the rows do not add up
    to the number of devices that are not compliant.

    Requires the DeviceManagementConfiguration.Read.All permission.
.PARAMETER OutputPath
    Optional path to export results as CSV. If not specified, results are returned
    to the pipeline.
.EXAMPLE
    PS> . .\Common\Connect-Service.ps1
    PS> Connect-Service -Service Graph -Scopes 'DeviceManagementConfiguration.Read.All'
    PS> .\Intune\Get-ComplianceSettingReport.ps1

    Lists the compliance settings, with the ones that most devices fail first.
.EXAMPLE
    PS> .\Intune\Get-ComplianceSettingReport.ps1 -OutputPath '.\compliance-settings.csv'

    Exports the list to CSV.
.NOTES
    Settings Checked: device counts per compliance setting
#>
[CmdletBinding()]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

# Verify Graph connection
if (-not (Assert-GraphConnection)) { return }

if (-not (Get-Command -Name Invoke-SafeGraphRequest -ErrorAction SilentlyContinue)) {
    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
}

# Names from the Intune admin center for settings whose ID does not say what they check.
# The first three belong to the policy that Intune applies to every device.
$settingNames = @{
    RequireDeviceCompliancePolicyAssigned    = 'Has a compliance policy assigned'
    RequireRemainContact                     = 'Is active'
    RequireUserExistence                     = 'Enrolled user exists'
    BitLockerEnabled                         = 'BitLocker'
    SecureBootEnabled                        = 'Secure Boot'
    CodeIntegrityEnabled                     = 'Code integrity'
    TpmRequired                              = 'Trusted Platform Module (TPM)'
    ActiveFirewallRequired                   = 'Firewall'
    AntivirusRequired                        = 'Antivirus'
    AntiSpywareRequired                      = 'Antispyware'
    DefenderEnabled                          = 'Microsoft Defender Antimalware'
    RtpEnabled                               = 'Real-time protection'
    SignatureOutOfDate                       = 'Microsoft Defender security intelligence up to date'
    StorageRequireEncryption                 = 'Encryption of data storage on the device'
    OsMinimumVersion                         = 'Minimum OS version'
    OsMaximumVersion                         = 'Maximum OS version'
    SecurityBlockJailbrokenDevices           = 'Jailbroken or rooted devices'
}

function ConvertTo-ComplianceSettingName {
    # 'Windows10CompliancePolicy.PasswordRequired' reads as 'Password required'.
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$SettingId, [string]$Name)
    $key = @($SettingId -split '\.')[-1]
    if ($key -and $settingNames.ContainsKey($key)) { return $settingNames[$key] }
    $text = if ($Name) { $Name } else { $key }
    if (-not $text) { return 'Unnamed setting' }
    # A name with spaces is already text for people
    if ($text -match '\s') { return $text.Trim() }
    $words = @(@($text -split '\.')[-1] -creplace '(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])', ' ' -split ' ')
    $rest = @($words | Select-Object -Skip 1 | ForEach-Object { if ($_ -cmatch '^[A-Z]{2,}') { $_ } else { $_.ToLowerInvariant() } })
    $first = $words[0].Substring(0, 1).ToUpperInvariant() + $words[0].Substring(1)
    (@($first) + $rest) -join ' '
}

$platformNames = @{
    android            = 'Android'
    androidForWork     = 'Android Enterprise'
    androidWorkProfile = 'Android Enterprise'
    ios                = 'iOS'
    macOS              = 'macOS'
    windows10AndLater  = 'Windows'
    windows81AndLater  = 'Windows 8.1'
    all                = 'All platforms'
}

Write-Verbose 'Retrieving device counts per Intune compliance setting...'

try {
    $graphParams = @{
        Uri              = '/v1.0/deviceManagement/deviceCompliancePolicySettingStateSummaries'
        ExpectCollection = $true
        ErrorAction      = 'Stop'
    }
    $summaries = @((Invoke-SafeGraphRequest @graphParams)['value'])
}
catch {
    Write-Warning "Could not retrieve Intune compliance settings. Ensure Intune is licensed and permissions are granted: $($_.Exception.Message)"
    return
}

$results = foreach ($summary in $summaries) {
    if (-not $summary) { continue }
    $platform = [string]$summary['platformType']
    [PSCustomObject]@{
        Setting        = ConvertTo-ComplianceSettingName -SettingId $summary['setting'] -Name $summary['settingName']
        Platform       = if ($platformNames.ContainsKey($platform)) { $platformNames[$platform] } else { $platform }
        NotCompliant   = [int]$summary['nonCompliantDeviceCount']
        Error          = [int]$summary['errorDeviceCount']
        Conflict       = [int]$summary['conflictDeviceCount']
        Compliant      = [int]$summary['compliantDeviceCount'] + [int]$summary['remediatedDeviceCount']
        NotEvaluated   = [int]$summary['unknownDeviceCount']
        NotApplicable  = [int]$summary['notApplicableDeviceCount']
        SettingId      = $summary['setting']
    }
}

$results = @($results | Sort-Object -Property @{ Expression = 'NotCompliant'; Descending = $true }, Setting, Platform)

if (-not $results.Count) {
    Write-Verbose 'Intune returned no compliance settings.'
    Write-Output @()
    return
}

Write-Verbose "Total compliance settings: $($results.Count)"

if ($OutputPath) {
    $results | Export-Csv -Path $OutputPath -Encoding UTF8
    Write-Output "Exported $($results.Count) compliance settings to $OutputPath"
}
else {
    Write-Output $results
}
