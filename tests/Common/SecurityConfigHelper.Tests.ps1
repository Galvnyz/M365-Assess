BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
}

Describe 'Add-SecuritySetting - remediation fallback' {
    BeforeEach {
        $ctx = Initialize-SecurityConfig
        $global:M365AssessRegistry = @{
            'ENTRA-MFA-001' = [PSCustomObject]@{ remediation = 'Registry remediation text' }
        }
    }
    AfterEach {
        Remove-Variable -Name M365AssessRegistry -Scope Global -ErrorAction SilentlyContinue
    }

    It 'Uses hardcoded Remediation when provided' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'MFA' -Setting 'MFA Policy' -CurrentValue 'Enabled' `
            -RecommendedValue 'Enabled' -Status 'Pass' `
            -CheckId 'ENTRA-MFA-001' -Remediation 'Hardcoded text'
        $ctx.Settings[0].Remediation | Should -Be 'Hardcoded text'
    }

    It 'Falls back to registry remediation when Remediation param is empty' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'MFA' -Setting 'MFA Policy' -CurrentValue 'Enabled' `
            -RecommendedValue 'Enabled' -Status 'Pass' `
            -CheckId 'ENTRA-MFA-001' -Remediation ''
        $ctx.Settings[0].Remediation | Should -Be 'Registry remediation text'
    }

    It 'Leaves Remediation empty when param is empty and CheckId has no registry entry' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'MFA' -Setting 'Unknown Check' -CurrentValue 'x' `
            -RecommendedValue 'x' -Status 'Info' `
            -CheckId 'UNKNOWN-001' -Remediation ''
        $ctx.Settings[0].Remediation | Should -Be ''
    }
}

Describe 'Add-Setting - centralized wrapper (#958)' {
    BeforeEach {
        $ctx = Initialize-SecurityConfig
    }

    It 'adds a finding to the active context set by Initialize-SecurityConfig' {
        Add-Setting -Category 'Test' -Setting 'Shared wrapper' -CurrentValue 'x' `
            -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001'
        $ctx.Settings.Count       | Should -Be 1
        $ctx.Settings[0].Setting  | Should -Be 'Shared wrapper'
        $ctx.Settings[0].CheckId  | Should -Be 'TEST-001.1'
    }

    It 'sub-numbers repeated CheckIds like the canonical helper' {
        Add-Setting -Category 'T' -Setting 'a' -CurrentValue 'x' -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001'
        Add-Setting -Category 'T' -Setting 'b' -CurrentValue 'x' -RecommendedValue 'y' -Status 'Fail' -CheckId 'TEST-001'
        $ctx.Settings[0].CheckId | Should -Be 'TEST-001.1'
        $ctx.Settings[1].CheckId | Should -Be 'TEST-001.2'
    }

    It 'forwards structured evidence fields to the canonical helper' {
        Add-Setting -Category 'T' -Setting 'e' -CurrentValue 'x' -RecommendedValue 'y' `
            -Status 'Pass' -CheckId 'TEST-001' -ObservedValue 'true' -EvidenceSource '/x'
        $ctx.Settings[0].ObservedValue  | Should -Be 'true'
        $ctx.Settings[0].EvidenceSource | Should -Be '/x'
    }

    It 'throws a clear error when called before Initialize-SecurityConfig' {
        Remove-Variable -Name ActiveSecurityConfig -Scope Script -ErrorAction SilentlyContinue
        {
            Add-Setting -Category 'T' -Setting 'orphan' -CurrentValue 'x' -RecommendedValue 'y' -Status 'Pass'
        } | Should -Throw -ExpectedMessage '*Initialize-SecurityConfig*'
    }
}

Describe 'Add-SecuritySetting - status taxonomy (#774)' {
    BeforeEach {
        $ctx = Initialize-SecurityConfig
    }

    It 'Accepts <Status> as a valid status value' -ForEach @(
        @{ Status = 'Pass' }
        @{ Status = 'Fail' }
        @{ Status = 'Warning' }
        @{ Status = 'Review' }
        @{ Status = 'Info' }
        @{ Status = 'Skipped' }
        @{ Status = 'Unknown' }
        @{ Status = 'NotApplicable' }
        @{ Status = 'NotLicensed' }
    ) {
        {
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting "Status $Status" -CurrentValue 'x' `
                -RecommendedValue 'y' -Status $Status -CheckId 'TEST-001'
        } | Should -Not -Throw

        $ctx.Settings[-1].Status | Should -Be $Status
    }

    It 'Rejects an invalid status value' {
        {
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting 'Invalid' -CurrentValue 'x' `
                -RecommendedValue 'y' -Status 'BananaPancakes' -CheckId 'TEST-001'
        } | Should -Throw -ExpectedMessage '*BananaPancakes*'
    }
}

Describe 'Add-SecuritySetting - structured evidence schema (D1 #785)' {
    BeforeEach {
        $ctx = Initialize-SecurityConfig
    }

    It 'Defaults all 8 evidence fields to empty/null when omitted' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'Test' -Setting 'no evidence' -CurrentValue 'x' `
            -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001'
        $row = $ctx.Settings[0]
        $row.ObservedValue      | Should -Be ''
        $row.ExpectedValue      | Should -Be ''
        $row.EvidenceSource     | Should -Be ''
        $row.EvidenceTimestamp  | Should -Be ''
        $row.CollectionMethod   | Should -Be ''
        $row.PermissionRequired | Should -Be ''
        $row.Confidence         | Should -BeNullOrEmpty
        $row.Limitations        | Should -Be ''
    }

    It 'Round-trips populated evidence fields onto the output PSCustomObject' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'Test' -Setting 'with evidence' -CurrentValue 'x' `
            -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001' `
            -ObservedValue 'true' -ExpectedValue 'true' `
            -EvidenceSource '/test/endpoint' -EvidenceTimestamp '2026-04-26T10:00:00Z' `
            -CollectionMethod 'Direct' -PermissionRequired 'Test.Read.All' `
            -Confidence 0.95 -Limitations 'tested in lab tenant only'
        $row = $ctx.Settings[0]
        $row.ObservedValue      | Should -Be 'true'
        $row.ExpectedValue      | Should -Be 'true'
        $row.EvidenceSource     | Should -Be '/test/endpoint'
        $row.EvidenceTimestamp  | Should -Be '2026-04-26T10:00:00Z'
        $row.CollectionMethod   | Should -Be 'Direct'
        $row.PermissionRequired | Should -Be 'Test.Read.All'
        $row.Confidence         | Should -Be 0.95
        $row.Limitations        | Should -Be 'tested in lab tenant only'
    }

    It 'Rejects CollectionMethod values outside the controlled vocabulary' {
        {
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting 'bad method' -CurrentValue 'x' `
                -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001' `
                -CollectionMethod 'Hallucinated'
        } | Should -Throw
    }

    It 'Rejects Confidence outside the [0.0, 1.0] range' {
        {
            Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
                -Category 'Test' -Setting 'bad confidence' -CurrentValue 'x' `
                -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001' `
                -Confidence 1.5
        } | Should -Throw
    }

    It 'Accepts the legacy Evidence blob alongside structured fields' {
        Add-SecuritySetting -Settings $ctx.Settings -CheckIdCounter $ctx.CheckIdCounter `
            -Category 'Test' -Setting 'mixed' -CurrentValue 'x' `
            -RecommendedValue 'y' -Status 'Pass' -CheckId 'TEST-001' `
            -Evidence ([PSCustomObject]@{ rawCount = 7 }) -ObservedValue '7'
        $ctx.Settings[0].Evidence.rawCount | Should -Be 7
        $ctx.Settings[0].ObservedValue     | Should -Be '7'
    }
}

Describe 'Register-EvidenceGap (#1048)' {
    BeforeEach {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        $ctx = Initialize-SecurityConfig
        $script:row = @{
            Category         = 'Cat'
            Setting          = 'Thing'
            CurrentValue     = 'None'
            RecommendedValue = 'None'
            Remediation      = 'No action needed.'
        }
    }
    AfterEach {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }

    Context 'when a check depends on an unreadable source' {
        It 'should rewrite <Status> to Unknown' -ForEach @(
            @{ Status = 'Pass' }, @{ Status = 'Fail' }, @{ Status = 'Warning' }, @{ Status = 'Review' }
        ) {
            Register-EvidenceGap -Source 'widgets' -Reason 'Forbidden (403)' -CheckId 'X-TEST-001'
            Add-Setting @script:row -Status $Status -CheckId 'X-TEST-001'
            $ctx.Settings[0].Status | Should -Be 'Unknown'
            $ctx.Settings[0].CurrentValue | Should -Be 'Not evaluated: could not read widgets'
            $ctx.Settings[0].Limitations | Should -Be 'Evidence unavailable: widgets (Forbidden (403)).'
            $ctx.Settings[0].Remediation | Should -Match 'No conclusion can be drawn'
        }

        It 'should drop evidence computed from the empty stand-in' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-TEST-001'
            Add-Setting @script:row -Status 'Pass' -CheckId 'X-TEST-001' -Evidence ([PSCustomObject]@{ Count = 0 }) -ObservedValue '0'
            $ctx.Settings[0].Evidence | Should -BeNullOrEmpty
            $ctx.Settings[0].ObservedValue | Should -Be ''
        }

        It 'should leave Info alone by default but note the gap' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-TEST-001'
            Add-Setting @script:row -Status 'Info' -CheckId 'X-TEST-001'
            $ctx.Settings[0].Status | Should -Be 'Info'
            $ctx.Settings[0].Limitations | Should -Match 'Evidence unavailable: widgets'
        }

        It 'should keep only the first line of the reason and cap its length' {
            Register-EvidenceGap -Source 'widgets' -Reason ("first line`nsecond line") -CheckId 'X-TEST-001'
            Register-EvidenceGap -Source 'gadgets' -Reason ('x' * 500) -CheckId 'X-TEST-002'
            $ctx.EvidenceGaps['X-TEST-001'][0].Reason | Should -Be 'first line'
            $ctx.EvidenceGaps['X-TEST-002'][0].Reason.Length | Should -Be 303
        }

        It 'keeps the status of a Graph request error, which is on the second line' {
            $graphError = "GET https://graph.microsoft.com/v1.0/security/alerts_v2?`$filter=severity eq 'high'`nHTTP/2.0 403 Forbidden`nCache-Control: no-cache`n`n{`"error`":{`"code`":`"Forbidden`"}}"
            Register-EvidenceGap -Source 'Defender alerts' -Reason $graphError -CheckId 'X-TEST-001'
            $ctx.EvidenceGaps['X-TEST-001'][0].Reason | Should -Be 'HTTP 403 Forbidden, GET https://graph.microsoft.com/v1.0/security/alerts_v2'
        }
    }

    Context 'when only a clean result is unsupported' {
        BeforeEach {
            Register-EvidenceGap -Source '2 of 5 lookups' -Reason 'denied' -CheckId 'X-TEST-001' -Status 'Pass'
        }

        It 'should rewrite Pass to Unknown' {
            Add-Setting @script:row -Status 'Pass' -CheckId 'X-TEST-001'
            $ctx.Settings[0].Status | Should -Be 'Unknown'
        }

        It 'should keep a verified violation and note the gap' {
            Add-Setting @script:row -Status 'Fail' -CheckId 'X-TEST-001' -CurrentValue '1 bad item'
            $ctx.Settings[0].Status | Should -Be 'Fail'
            $ctx.Settings[0].CurrentValue | Should -Be '1 bad item'
            $ctx.Settings[0].Limitations | Should -Match '2 of 5 lookups'
        }
    }

    Context 'when a check has no gap' {
        It 'should pass the result through untouched' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-OTHER-001'
            Add-Setting @script:row -Status 'Pass' -CheckId 'X-TEST-001'
            $ctx.Settings[0].Status | Should -Be 'Pass'
            $ctx.Settings[0].Limitations | Should -Be ''
        }

        It 'should not carry gaps into the next collector' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-TEST-001'
            $next = Initialize-SecurityConfig
            Add-Setting @script:row -Status 'Pass' -CheckId 'X-TEST-001'
            $next.Settings[0].Status | Should -Be 'Pass'
        }
    }

    Context 'when a gapped check never emits a row' {
        It 'should add an Unknown row at export, named from the registration' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-TEST-001', 'X-TEST-002' -Category 'Cat' -SettingName @{ 'X-TEST-002' = 'Second thing' }
            Add-Setting @script:row -Status 'Pass' -CheckId 'X-TEST-001'
            $report = @(Export-SecurityConfigReport -Settings $ctx.Settings -ServiceLabel 'Test')
            $report.Count | Should -Be 2
            $added = $report | Where-Object { $_.CheckId -eq 'X-TEST-002.1' }
            $added.Status | Should -Be 'Unknown'
            $added.Setting | Should -Be 'Second thing'
            $added.Category | Should -Be 'Cat'
        }

        It 'should not add the row twice when export runs again' {
            Register-EvidenceGap -Source 'widgets' -Reason 'denied' -CheckId 'X-TEST-001'
            $null = Export-SecurityConfigReport -Settings $ctx.Settings -ServiceLabel 'Test'
            $report = @(Export-SecurityConfigReport -Settings $ctx.Settings -ServiceLabel 'Test')
            $report.Count | Should -Be 1
        }
    }
}

Describe 'Add-Setting -RequiredValue (#1050)' {
    BeforeAll {
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
        . "$PSScriptRoot/../../src/M365-Assess/Common/SecurityConfigHelper.ps1"
    }

    BeforeEach {
        $ctx = Initialize-SecurityConfig
    }

    It 'turns a Pass reached on a missing value into Unknown' {
        $p = @{
            Category = 'Meeting Policy'; Setting = 'Anonymous Users Can Join Meeting'; CurrentValue = ''
            RecommendedValue = 'False'; Status = 'Pass'; CheckId = 'TEAMS-MEETING-001'
            RequiredValue = @{ allowAnonymousUsersToJoinMeeting = $null }
            EvidenceSource = '/beta/teamwork/teamsMeetingPolicy'
        }
        Add-Setting @p
        $row = $ctx.Settings[0]
        $row.Status | Should -Be 'Unknown'
        $row.CurrentValue | Should -Be 'Not evaluated: allowAnonymousUsersToJoinMeeting not returned'
        $row.Limitations | Should -Match 'teamsMeetingPolicy'
    }

    It 'turns a numeric comparison on a missing value into Unknown' {
        # $null -le 15 is $true in PowerShell, so a missing quota used to pass.
        Add-Setting -Category 'Device Management' -Setting 'Maximum Devices Per User' -CurrentValue '' `
            -RecommendedValue '15 or fewer' -Status 'Pass' -CheckId 'ENTRA-DEVICE-002' -RequiredValue @{ userDeviceQuota = $null }
        $ctx.Settings[0].Status | Should -Be 'Unknown'
    }

    It 'keeps the verdict when the value is present, including $false and 0' {
        Add-Setting -Category 'c' -Setting 'false value' -CurrentValue 'False' -RecommendedValue 'False' `
            -Status 'Pass' -CheckId 'TEAMS-MEETING-001' -RequiredValue @{ allowAnonymousUsersToJoinMeeting = $false }
        Add-Setting -Category 'c' -Setting 'zero value' -CurrentValue '0' -RecommendedValue '0' `
            -Status 'Fail' -CheckId 'ENTRA-DEVICE-002' -RequiredValue @{ userDeviceQuota = 0 }
        $ctx.Settings[0].Status | Should -Be 'Pass'
        $ctx.Settings[1].Status | Should -Be 'Fail'
    }

    It 'leaves Skipped and Info results alone' {
        Add-Setting -Category 'c' -Setting 's' -CurrentValue 'Not assessed' -RecommendedValue 'n/a' `
            -Status 'Skipped' -CheckId 'TEAMS-MEETING-001' -RequiredValue @{ x = $null }
        $ctx.Settings[0].Status | Should -Be 'Skipped'
    }

    AfterAll {
        Remove-Item Function:\Update-CheckProgress -ErrorAction SilentlyContinue
    }
}
