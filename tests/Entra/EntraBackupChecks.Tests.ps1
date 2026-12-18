Describe 'EntraBackupChecks (#1097)' {
    BeforeAll {
        function global:Update-CheckProgress {
            param($CheckId, $Setting, $Status)
        }

        Mock Import-Module { }

        . "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
        . "$PSScriptRoot/../../src/M365-Assess/Common/Invoke-SafeGraphRequest.ps1"

        # Service: enabled, disabled, AppNotRegistered, Denied. Policies: active policy
        # counts per workload, or 'throw' to deny the policy reads.
        function Invoke-BackupCheck {
            param(
                [string]$Service = 'enabled',
                [object]$Policies = @{ SharePoint = 1; Exchange = 0; OneDrive = 0 },
                [string]$Environment = 'Global',
                [string]$AuthType = 'AppOnly',
                [string[]]$Scopes = @('BackupRestore-Configuration.Read.All')
            )
            $script:fxService = $Service
            $script:fxPolicies = $Policies
            $script:fxEnvironment = $Environment
            $script:fxAuthType = $AuthType
            $script:fxScopes = $Scopes

            # Local stub: the check is dot-sourced below, so it resolves this one.
            function Get-MgContext { [CmdletBinding()] param() [PSCustomObject]@{ AuthType = $script:fxAuthType; Environment = $script:fxEnvironment; Scopes = $script:fxScopes } }
            Mock Invoke-MgGraphRequest {
                param($Method, $Uri)
                if ($Uri -like '*/solutions/backupRestore') {
                    switch ($script:fxService) {
                        'AppNotRegistered' { throw 'Response status code does not indicate success: Forbidden (Forbidden). {"error":{"code":"AppNotRegistered","message":"Service app is not found. Please register this service app"}}' }
                        'DelegatedDenied'  { throw 'Response status code does not indicate success: Forbidden (Forbidden). {"error":{"code":"UnknownError","message":""}}' }
                        'Denied'           { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                        'AppOnlyUnknown'   { throw "GET https://graph.microsoft.com/v1.0/solutions/backupRestore`nHTTP/1.1 403 Forbidden`n`n{`"error`":{`"code`":`"UnknownError`",`"message`":`"`"}}" }
                    }
                    return @{ serviceStatus = @{ status = $script:fxService } }
                }
                if ($script:fxPolicies -eq 'throw') { throw 'Response status code does not indicate success: Forbidden (Forbidden).' }
                $name = if ($Uri -like '*sharePoint*') { 'SharePoint' } elseif ($Uri -like '*exchange*') { 'Exchange' } else { 'OneDrive' }
                $items = @(for ($i = 0; $i -lt [int]$script:fxPolicies[$name]; $i++) { @{ displayName = "p$i"; status = 'active' } })
                $items += @{ displayName = 'old'; status = 'inactive' }
                return @{ value = $items }
            }

            $ctx            = Initialize-SecurityConfig
            $settings       = $ctx.Settings
            $checkIdCounter = $ctx.CheckIdCounter
            $null = . "$PSScriptRoot/../../src/M365-Assess/Entra/EntraBackupChecks.ps1" 3>$null
            $script:lastGaps = $ctx.EvidenceGaps
            , $settings
        }

        function Get-BackupRow { param($Rows) $Rows | Where-Object Setting -EQ 'Microsoft 365 Backup' }
    }

    It 'passes when the service is enabled with an active protection policy' {
        $row = Get-BackupRow (Invoke-BackupCheck -Service enabled)
        $row.Status | Should -Be 'Pass'
        $row.CurrentValue | Should -Match 'SharePoint: 1, Exchange: 0, OneDrive: 0'
    }

    It 'warns when the service is enabled but protects nothing' {
        (Get-BackupRow (Invoke-BackupCheck -Service enabled -Policies @{ SharePoint = 0; Exchange = 0; OneDrive = 0 })).Status | Should -Be 'Warning'
    }

    It 'does not grade a paid add-on that is turned off' {
        (Get-BackupRow (Invoke-BackupCheck -Service disabled)).Status | Should -Be 'NotApplicable'
    }

    It 'reports AppNotRegistered (never set up) as NotApplicable, not a finding or a gap' {
        $row = Get-BackupRow (Invoke-BackupCheck -Service AppNotRegistered)
        $row.Status | Should -Be 'NotApplicable'
        $row.CurrentValue | Should -Match 'Not set up'
        @($script:lastGaps.Keys).Count | Should -Be 0
    }

    It 'registers an evidence gap with the permission when the read is denied' {
        $null = Invoke-BackupCheck -Service Denied
        $script:lastGaps['BACKUP-ENABLED-001'][0].PermissionRequired | Should -Be 'BackupRestore-Configuration.Read.All'
    }

    It 'tells an interactive run to use app-only auth when Backup refuses a delegated read' {
        $null = Invoke-BackupCheck -Service DelegatedDenied -AuthType Delegated
        $gap = $script:lastGaps['BACKUP-ENABLED-001'][0]
        $gap.Reason | Should -Match 'app-only'
        $gap.Reason | Should -Match 'certificate profile'
    }

    It 'keeps the HTTP status and error code in the gap reason (#1233)' {
        $null = Invoke-BackupCheck -Service AppOnlyUnknown -Scopes @()
        $gap = $script:lastGaps['BACKUP-ENABLED-001'][0]
        $gap.Reason | Should -Match 'HTTP 403'
        $gap.Reason | Should -Match 'code UnknownError'
    }

    It 'says the permission is present when an app-only 403 UnknownError has it (#1233)' {
        $null = Invoke-BackupCheck -Service AppOnlyUnknown
        $gap = $script:lastGaps['BACKUP-ENABLED-001'][0]
        $gap.Reason | Should -Match 'HTTP 403, code UnknownError'
        $gap.Reason | Should -Match 'not a permission gap'
    }

    It 'does not pass when the protection policies cannot be read' {
        $row = Get-BackupRow (Invoke-BackupCheck -Service enabled -Policies 'throw')
        $row.Status | Should -Be 'Unknown'
    }

    It 'reports NotApplicable in GCC High' {
        (Get-BackupRow (Invoke-BackupCheck -Environment USGov)).Status | Should -Be 'NotApplicable'
    }
}
