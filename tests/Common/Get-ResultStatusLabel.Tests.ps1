Describe 'Not collected and Unknown result labels' {
    BeforeAll {
        $common = "$PSScriptRoot/../../src/M365-Assess/Common"
        . "$common/AssessmentDecisions.ps1"
        . "$common/SecurityConfigHelper.ps1"
        . "$common/Get-CollectionCoverage.ps1"
        function global:Update-CheckProgress { param($CheckId, $Setting, $Status) }
    }
    AfterAll { Remove-Item -Path 'Function:\Update-CheckProgress' -ErrorAction SilentlyContinue }

    It 'labels Status <Status> with method "<Method>" as <Expected>' -ForEach @(
        @{ Status = 'Unknown'; Method = ''; Expected = 'Not collected' }
        @{ Status = 'Unknown'; Method = 'Not collected'; Expected = 'Not collected' }
        @{ Status = 'Unknown'; Method = 'Derived'; Expected = 'Unknown' }
        @{ Status = 'Unknown'; Method = 'Direct'; Expected = 'Unknown' }
        @{ Status = 'Fail'; Method = ''; Expected = 'Fail' }
        @{ Status = 'NotLicensed'; Method = 'Not collected'; Expected = 'NotLicensed' }
    ) {
        Get-ResultStatusLabel -Row ([PSCustomObject]@{ Status = $Status; CollectionMethod = $Method }) | Should -BeExactly $Expected
    }

    It 'treats a row written before CollectionMethod existed as Not collected' {
        Get-ResultStatusLabel -Row ([PSCustomObject]@{ Status = 'Unknown' }) | Should -BeExactly 'Not collected'
    }

    It 'replaces a claimed method when the data source could not be read' {
        $ctx = Initialize-SecurityConfig
        Register-EvidenceGap -Source 'Fabric tenant settings' -Reason '403' -CheckId 'POWERBI-AUTH-001'
        $params = @{ Category = 'Power BI'; Setting = 'Block ResourceKey Authentication'; CurrentValue = 'x'; RecommendedValue = 'y'; Status = 'Fail'; CheckId = 'POWERBI-AUTH-001'; CollectionMethod = 'Direct' }
        Add-Setting @params
        $ctx.Settings[0].Status | Should -Be 'Unknown'
        Get-ResultStatusLabel -Row $ctx.Settings[0] | Should -BeExactly 'Not collected'
    }

    It 'replaces a claimed method when the service did not return the setting' {
        $ctx = Initialize-SecurityConfig
        $params = @{ Category = 'c'; Setting = 's'; CurrentValue = 'x'; RecommendedValue = 'y'; Status = 'Pass'; CheckId = 'ENTRA-DEVICE-002'; CollectionMethod = 'Direct'; RequiredValue = @{ quota = $null } }
        Add-Setting @params
        Get-ResultStatusLabel -Row $ctx.Settings[0] | Should -BeExactly 'Not collected'
    }

    It 'separates an indicator check that read nothing from one that read a part' -ForEach @(
        @{ Examined = 0; Expected = 'Not collected' }
        @{ Examined = 3; Expected = 'Unknown' }
    ) {
        $ctx = Initialize-SecurityConfig
        $coverage = [PSCustomObject]@{ Scope = 'mailboxes'; Total = 5; Examined = $Examined; Complete = $false; Errors = @('denied') }
        $params = @{ CheckId = 'IOC-FORWARD-001'; Category = 'Mailbox'; Setting = 'Forwarding'; Coverage = $coverage; HitStatus = 'Warning'; Window = 'current settings'; RecommendedValue = 'None'; Remediation = 'Review' }
        Add-IndicatorSetting @params
        $ctx.Settings[0].Status | Should -Be 'Unknown'
        Get-ResultStatusLabel -Row $ctx.Settings[0] | Should -BeExactly $Expected
    }
}
