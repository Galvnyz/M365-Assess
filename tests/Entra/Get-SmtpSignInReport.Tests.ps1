Describe 'Get-SmtpSignInReport' {
    BeforeAll {
        function Assert-GraphConnection { return $true }
        function Invoke-MgGraphRequest { param($Method, $Uri, $OutputType) }
        $script:collector = "$PSScriptRoot/../../src/M365-Assess/Entra/Get-SmtpSignInReport.ps1"
        function New-SignIn { param($Upn, $At, $Ip) @{ userId = "id-$Upn"; userPrincipalName = $Upn; userDisplayName = "Name $Upn"; createdDateTime = $At; ipAddress = $Ip } }
    }

    It 'asks once for the successful password sign-ins of both kinds and groups them by account' {
        Mock Invoke-MgGraphRequest {
            @{ value = @(
                    (New-SignIn 'scanner@contoso.com' '2026-12-30T08:00:00Z' '203.0.113.5')
                    (New-SignIn 'scanner@contoso.com' '2026-12-29T08:00:00Z' '203.0.113.6')
                    (New-SignIn 'crm@contoso.com' '2026-12-01T08:00:00Z' '203.0.113.5')
                ) }
        }
        $rows = @(. $script:collector)
        $rows[0].RowType | Should -Be 'Coverage'
        $rows[0].DataStatus | Should -Be 'Read'
        $rows[1..2].UserPrincipalName | Should -Be 'scanner@contoso.com', 'crm@contoso.com'
        $rows[1].SignIns | Should -Be 2
        $rows[1].LastSignIn | Should -Be '2026-12-30T08:00:00Z'
        $rows[1].IPAddresses | Should -Be '203.0.113.5; 203.0.113.6'
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter {
            $Uri -like '/beta/auditLogs/signIns*' -and $Uri -like "*clientAppUsed eq 'Authenticated SMTP'*" -and $Uri -like '*status/errorCode eq 0*' -and
            $Uri -like '*interactiveUser*' -and $Uri -like '*nonInteractiveUser*'
        }
    }

    It 'says that the log is incomplete when the page limit is reached' {
        Mock Invoke-MgGraphRequest { @{ value = @(New-SignIn 'scanner@contoso.com' '2026-12-30T08:00:00Z' ''); '@odata.nextLink' = 'https://graph.microsoft.com/beta/auditLogs/signIns?$skiptoken=1' } }
        $rows = @(. $script:collector -MaxPages 2)
        $rows[0].DataStatus | Should -Be 'Incomplete'
        $rows[0].SignIns | Should -Be 2
        $rows[1].SignIns | Should -Be 2
        Should -Invoke Invoke-MgGraphRequest -Times 2 -Exactly
    }

    It 'keeps a read log without sign-ins apart from an unread one' {
        Mock Invoke-MgGraphRequest { @{ value = @() } }
        $rows = @(. $script:collector)
        $rows.Count | Should -Be 1
        $rows[0].DataStatus | Should -Be 'Read'
        $rows[0].SignIns | Should -Be 0
    }

    It 'says <Expected> when Graph answers "<Message>"' -ForEach @(
        @{ Message = 'Neither tenant is B2C or tenant doesn''t have premium license'; Expected = 'Not licensed' }
        @{ Message = 'Response status code does not indicate success: Forbidden (Forbidden).'; Expected = 'Not read' }
    ) {
        $script:answer = $Message
        Mock Invoke-MgGraphRequest { throw $script:answer }
        $rows = @(. $script:collector 3>$null)
        $rows.Count | Should -Be 1
        $rows[0].DataStatus | Should -Be $Expected
        $rows[0].Reason | Should -Not -BeNullOrEmpty
    }

    It 'does not call the log read when a later page fails' {
        $script:calls = 0
        Mock Invoke-MgGraphRequest {
            if ($script:calls++) { throw 'Bad request' }
            @{ value = @(New-SignIn 'scanner@contoso.com' '2026-12-30T08:00:00Z' ''); '@odata.nextLink' = 'https://graph.microsoft.com/beta/auditLogs/signIns?$skiptoken=1' }
        }
        $rows = @(. $script:collector 3>$null)
        $rows[0].DataStatus | Should -Be 'Incomplete'
        $rows[1].UserPrincipalName | Should -Be 'scanner@contoso.com'
    }
}
