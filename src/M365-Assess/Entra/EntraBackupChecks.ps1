# -------------------------------------------------------------------
# Microsoft 365 Backup (#1097)
# Runs in shared scope: $settings, $checkIdCounter, Add-Setting
#
#   BACKUP-ENABLED-001  Microsoft 365 Backup enabled and protecting content
#
# /solutions/backupRestore returns 403 AppNotRegistered when Microsoft 365
# Backup has not been set up for the tenant (pay-as-you-go billing not
# configured), even with BackupRestore-Configuration.Read.All granted.
# Microsoft 365 Backup is a separately billed add-on, so a tenant that has not
# activated it (AppNotRegistered or service status disabled) is NotApplicable,
# not a finding. Once it is turned on, the check grades its protection policies.
# Delegated (interactive) sign-ins get a bare 403 UnknownError whether or not
# Backup is set up, so only app-only runs can tell; a delegated 403 is reported
# as a gap that says to use app-only auth.
# Microsoft 365 Backup is commercial-cloud only.
# -------------------------------------------------------------------

$backupSetting = 'Microsoft 365 Backup'
$backupRecommended = 'Enabled, with active protection policies for SharePoint, Exchange and OneDrive'
$backupRemediation = 'Microsoft 365 admin center > Settings > Microsoft 365 Backup: set up pay-as-you-go billing, turn on the service, and create protection policies for the SharePoint sites, Exchange mailboxes and OneDrive accounts that hold critical or regulated data.'

$backupEnvironment = $null
$backupAuthType = $null
$backupScopes = @()
try {
    $backupContext = Get-MgContext -ErrorAction Stop
    $backupEnvironment = [string]$backupContext.Environment
    $backupAuthType = [string]$backupContext.AuthType
    $backupScopes = @($backupContext.Scopes)
}
catch { Write-Verbose "Could not read the Graph environment: $($_.Exception.Message)" }

if ($backupEnvironment -in @('USGov', 'USGovDoD', 'China')) {
    $settingParams = @{
        Category         = 'Backup'
        Setting          = $backupSetting
        CurrentValue     = "Microsoft 365 Backup is not offered in the $backupEnvironment cloud"
        RecommendedValue = $backupRecommended
        Status           = 'NotApplicable'
        CheckId          = 'BACKUP-ENABLED-001'
        Remediation      = 'Use a supported third-party backup service for Microsoft 365 content in this cloud.'
    }
    Add-Setting @settingParams
}
else {
    $backupStatus = $null
    $backupNeverSetUp = $false
    try {
        Write-Verbose 'Checking Microsoft 365 Backup...'
        # Single object, not a collection page.
        $backupResp = Invoke-MgGraphRequest -Method GET -Uri '/v1.0/solutions/backupRestore' -ErrorAction Stop
        if ($backupResp -and $backupResp['serviceStatus']) { $backupStatus = [string]$backupResp['serviceStatus']['status'] }
        if (-not $backupStatus) { throw 'serviceStatus.status was not returned' }
    }
    catch {
        $backupError = "$($_.Exception.Message) $($_.ErrorDetails.Message)"
        if ($backupError -match 'AppNotRegistered|Service app is not found') {
            $backupNeverSetUp = $true
        }
        else {
            # Keep the HTTP status and Graph error code (#1233): "$_" alone is often only
            # the request line ("GET https://..."), which can't tell a permission gap
            # from a service-side refusal.
            $backupHttp = 0
            try { $backupHttp = [int]$_.Exception.Response.StatusCode } catch { Write-Debug 'No response status property.' }
            if (-not $backupHttp -and $backupError -match 'HTTP/[\d.]+\s+(\d{3})') { $backupHttp = [int]$Matches[1] }
            if (-not $backupHttp -and $backupError -match '\b(4\d\d|5\d\d)\b') { $backupHttp = [int]$Matches[1] }
            if (-not $backupHttp) {
                switch -Regex ($backupError) {
                    'Forbidden'    { $backupHttp = 403; break }
                    'Unauthorized' { $backupHttp = 401; break }
                    'NotFound'     { $backupHttp = 404; break }
                }
            }
            $backupCode = if ($backupError -match '"code"\s*:\s*"([^"]+)"') { $Matches[1] } else { '' }
            $backupFirstLine = ("$_" -split "`r?`n")[0].Trim()
            $backupDetail = @(
                if ($backupHttp) { "HTTP $backupHttp" }
                if ($backupCode) { "code $backupCode" }
            ) -join ', '
            $backupReason = if ($backupDetail) { "$backupDetail; $backupFirstLine" } else { $backupFirstLine }
            if ($backupAuthType -ne 'Delegated' -and $backupHttp -eq 403 -and $backupCode -eq 'UnknownError' -and
                $backupScopes -contains 'BackupRestore-Configuration.Read.All') {
                $backupReason = 'HTTP 403, code UnknownError: Microsoft 365 Backup reported no usable status for this tenant. The token has BackupRestore-Configuration.Read.All, so this is not a permission gap; confirm the service state in the Microsoft 365 admin center > Settings > Microsoft 365 Backup'
            }
            $backupPermission = 'BackupRestore-Configuration.Read.All'
            if ($backupAuthType -eq 'Delegated' -and $backupError -match 'Forbidden|403') {
                $backupReason = 'Microsoft 365 Backup status can only be read with app-only (certificate) authentication; interactive sign-ins are refused whether or not Backup is set up. Run with a certificate profile to check it'
                $backupPermission = 'BackupRestore-Configuration.Read.All (application permission, app-only run)'
            }
            $gapParams = @{
                Source             = 'Microsoft 365 Backup service status'
                Reason             = $backupReason
                CheckId            = @('BACKUP-ENABLED-001')
                Category           = 'Backup'
                SettingName        = @{ 'BACKUP-ENABLED-001' = $backupSetting }
                EvidenceSource     = '/v1.0/solutions/backupRestore'
                PermissionRequired = $backupPermission
            }
            Register-EvidenceGap @gapParams
            $backupStatus = $null
        }
    }

    if ($backupStatus -or $backupNeverSetUp) {
        if ($backupNeverSetUp -or $backupStatus -eq 'disabled') {
            $notActiveValue = if ($backupNeverSetUp) { 'Not set up (Microsoft 365 Backup is a separately billed add-on)' } else { 'Service status: disabled' }
            $settingParams = @{
                Category         = 'Backup'
                Setting          = $backupSetting
                CurrentValue     = $notActiveValue
                RecommendedValue = $backupRecommended
                Status           = 'NotApplicable'
                CheckId          = 'BACKUP-ENABLED-001'
                Remediation      = 'Microsoft 365 Backup is an optional pay-as-you-go service and is not active in this tenant, so it is not graded. If the organization adopts it: ' + $backupRemediation
                EvidenceSource   = '/v1.0/solutions/backupRestore'
            }
            Add-Setting @settingParams
        }
        else {
            # Enabled (or locked by an admin): count active protection policies per workload.
            $policyCounts = [ordered]@{}
            $policyReadFailed = $false
            foreach ($workload in @(
                @{ Name = 'SharePoint'; Uri = '/v1.0/solutions/backupRestore/sharePointProtectionPolicies' }
                @{ Name = 'Exchange'; Uri = '/v1.0/solutions/backupRestore/exchangeProtectionPolicies' }
                @{ Name = 'OneDrive'; Uri = '/v1.0/solutions/backupRestore/oneDriveForBusinessProtectionPolicies' }
            )) {
                try {
                    $policyResp = Invoke-SafeGraphRequest -ExpectCollection -Method GET -Uri $workload.Uri -ErrorAction Stop
                    $policyCounts[$workload.Name] = @(@($policyResp['value']) | Where-Object { $_ -and [string]$_['status'] -match '^active' }).Count
                }
                catch {
                    $policyReadFailed = $true
                    $gapParams = @{
                        Source             = "Microsoft 365 Backup $($workload.Name) protection policies"
                        Reason             = "$_"
                        CheckId            = @('BACKUP-ENABLED-001')
                        Status             = @('Pass')
                        Category           = 'Backup'
                        SettingName        = @{ 'BACKUP-ENABLED-001' = $backupSetting }
                        EvidenceSource     = $workload.Uri
                        PermissionRequired = 'BackupRestore-Configuration.Read.All'
                    }
                    Register-EvidenceGap @gapParams
                }
            }

            $activeTotal = 0
            foreach ($count in $policyCounts.Values) { $activeTotal += $count }
            $countText = ($policyCounts.Keys | ForEach-Object { "$($_): $($policyCounts[$_])" }) -join ', '
            if (-not $countText) { $countText = 'not readable' }
            # A failed policy read with nothing active found: the Pass is turned into
            # Unknown by the evidence gap registered above (Status = Pass).
            $backupResult = if ($activeTotal -gt 0) { 'Pass' } elseif ($policyReadFailed) { 'Pass' } else { 'Warning' }
            $settingParams = @{
                Category         = 'Backup'
                Setting          = $backupSetting
                CurrentValue     = "Service status: $backupStatus. Active protection policies: $countText"
                RecommendedValue = $backupRecommended
                Status           = $backupResult
                CheckId          = 'BACKUP-ENABLED-001'
                Remediation      = $(if ($backupResult -eq 'Warning') { 'Backup is on but protects nothing. ' + $backupRemediation } else { 'No action needed. Review protection policy scope as sites and mailboxes change.' })
                EvidenceSource   = '/v1.0/solutions/backupRestore'
            }
            Add-Setting @settingParams
        }
    }
}
