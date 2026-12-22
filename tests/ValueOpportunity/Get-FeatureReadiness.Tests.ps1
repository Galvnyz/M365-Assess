BeforeAll {
    $script:moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$moduleRoot/ValueOpportunity/Get-FeatureReadiness.ps1"
    $script:map = Get-Content "$moduleRoot/controls/sku-feature-map.json" -Raw | ConvertFrom-Json
    function Get-TestReadiness {
        param([hashtable]$Results, [string]$FeatureId = 'identity-protection')
        $rows = foreach ($id in $Results.Keys) { [PSCustomObject]@{ FeatureId = $id; Result = $Results[$id] } }
        Get-FeatureReadiness -FeatureAdoption @($rows) -FeatureMap $script:map | Where-Object FeatureId -eq $FeatureId
    }
}

Describe 'Get-FeatureReadiness' {
    It 'is blocked when a prerequisite is <_>' -ForEach 'Not in use', 'Not licensed' {
        $row = Get-TestReadiness @{ 'identity-protection' = 'Not in use'; 'mfa-enforcement' = $_ }
        $row.ReadinessState | Should -Be 'Blocked'
        $row.Blockers | Should -Be 'Requires Multi-Factor Authentication'
    }

    It 'is ready when a prerequisite is <_>' -ForEach 'In use', 'Partly set up', 'Not verified' {
        $row = Get-TestReadiness @{ 'identity-protection' = 'Not in use'; 'mfa-enforcement' = $_ }
        $row.ReadinessState | Should -Be 'Ready'
        $row.Blockers | Should -BeNullOrEmpty
    }

    It 'never blocks a feature that is <_>' -ForEach 'In use', 'Partly set up' {
        $row = Get-TestReadiness @{ 'identity-protection' = $_; 'mfa-enforcement' = 'Not in use' }
        $row.ReadinessState | Should -Be 'In use'
        $row.Blockers | Should -BeNullOrEmpty
    }

    It 'does not block Conditional Access on Identity Protection' {
        (Get-TestReadiness @{ 'conditional-access' = 'Not in use'; 'identity-protection' = 'Not licensed' } -FeatureId 'conditional-access').ReadinessState | Should -Be 'Ready'
    }

    It 'names the license for a feature that needs one' {
        $row = Get-TestReadiness @{ 'identity-protection' = 'Not licensed' }
        $row.ReadinessState | Should -Be 'Not licensed'
        $row.Blockers | Should -Be 'Requires Microsoft Entra ID P2'
    }

    It 'reads the results of the run when called as a collector' {
        [PSCustomObject]@{ FeatureId = 'dlp-policies'; Result = 'Not in use' } | Export-Csv "$TestDrive/41-Feature-Adoption.csv"
        $row = & "$moduleRoot/ValueOpportunity/Get-FeatureReadiness.ps1" -ProjectRoot $moduleRoot -AssessmentFolder $TestDrive
        $row.ReadinessState | Should -Be 'Ready'
        $row.LearnUrl | Should -Match '^https://learn.microsoft.com/'
    }
}
