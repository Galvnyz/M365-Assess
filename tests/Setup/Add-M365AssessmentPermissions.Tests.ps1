Describe 'Standalone Add-M365AssessmentPermissions script' {
    BeforeAll {
        $null = New-Item -Path "$TestDrive/Setup" -ItemType Directory -Force
        $script:helper = "$TestDrive/Setup/Add-M365AssessmentPermissions.ps1"
        Copy-Item -LiteralPath "$PSScriptRoot/../../Setup/Add-M365AssessmentPermissions.txt" -Destination $script:helper
        # A downloaded script must never load neighboring files, even during profile saves.
        foreach ($name in 'PermissionDefinitions', 'Save-M365ConnectionProfile') {
            Set-Content -LiteralPath "$TestDrive/Setup/$name.ps1" -Value "throw 'Unexpected adjacent script execution'"
        }
        function Connect-MgGraph { param($TenantId, $Scopes, $ContextScope, $Environment, [switch]$NoWelcome) throw 'Unexpected Graph login' }
        function Disconnect-MgGraph { }
        function Get-MgContext { [pscustomobject]@{ Account = 'admin@contoso.com'; TenantId = '11111111-2222-3333-4444-555555555555' } }
        function Get-MgGraphOption { }
        function Set-MgGraphOption { param($DisableLoginByWAM) }
        function Get-MgApplication { param($Filter, [switch]$All) throw 'Unexpected app lookup' }
        function Get-MgServicePrincipal { param($Filter, $Property) [pscustomobject]@{ Id = 'app-sp'; DisplayName = 'Reader'; AppId = 'resolved-id' } }
        function Connect-ExchangeOnline { throw 'Unexpected Exchange login' }
        function New-SelfSignedCertificate { throw 'Unexpected certificate generation' }
    }

    BeforeEach {
        Mock Get-Module { [pscustomobject]@{ Name = 'stub' } } -ParameterFilter { $ListAvailable }
        Mock Connect-MgGraph { }
        Mock Disconnect-MgGraph { }
        Mock Get-MgApplication { [pscustomobject]@{ Id = 'app-object'; AppId = 'resolved-id'; DisplayName = 'Reader' } }
    }

    It 'matches the generated helper and has no dependency on M365-Assess or adjacent scripts' {
        $generated = Join-Path $TestDrive 'generated.ps1'
        & "$PSScriptRoot/../../scripts/Build-ConsentHelper.ps1" -OutputPath $generated
        $actual = (Get-Content -LiteralPath $script:helper -Raw).Replace("`r`n", "`n")
        $actual | Should -BeExactly (Get-Content -LiteralPath $generated -Raw) -Because 'run ./scripts/Build-ConsentHelper.ps1 after consent changes'
        $actual | Should -Match 'function Grant-M365AssessConsent'
        $actual | Should -Not -Match 'Import-Module|(?m)^\s*\.\s+\$'
    }

    It 'previews both PowerShell grants and the chosen roles without a sign-in or local certificate' {
        $preview = (& $script:helper -TenantId 'contoso' -CreateNew -AppDisplayName 'Reader' -LeastPrivilege -WhatIf 6>&1) -join "`n"
        $preview | Should -Match 'Office 365 Exchange Online - Exchange\.ManageAsApp'
        $preview | Should -Match 'Microsoft Exchange Online Protection - Exchange\.ManageAsApp'
        $preview | Should -Match 'Entra roles: Security Reader, Global Reader'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'repairs by client ID with an administrator and no private key or saved profile' {
        $result = & $script:helper -TenantId 'contoso' -ClientId 'resolved-id' -AdminUpn 'admin@contoso.com' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Confirm:$false 6>$null
        $result.ClientId | Should -Be 'resolved-id'
        $result.ConfigurationStatus | Should -Be 'Partial'
        $result.SkippedSteps | Should -Be @('API grants', 'Entra roles', 'Exchange role groups')
        Should -Invoke Connect-MgGraph -Times 1 -Exactly -ParameterFilter { ($Scopes -join ',') -eq 'Application.Read.All' }
        Test-Path -LiteralPath "$TestDrive/.m365assess.json" | Should -BeFalse
    }

    It 'resolves a unique registration by escaped display name in <cloudName> before delegated repair' -ForEach @(
        @{ cloudName = 'commercial'; graphName = 'Global' }
        @{ cloudName = 'gcc'; graphName = 'Global' }
        @{ cloudName = 'gcchigh'; graphName = 'USGov' }
        @{ cloudName = 'dod'; graphName = 'USGovDoD' }
    ) {
        $result = & $script:helper -TenantId 'contoso' -M365Environment $cloudName -AppDisplayName "O'Brien" -AdminUpn 'admin@contoso.com' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Confirm:$false 6>$null
        $result.ClientId | Should -Be 'resolved-id'
        Should -Invoke Connect-MgGraph -Times 2 -Exactly -ParameterFilter {
            $TenantId -eq 'contoso' -and $Environment -eq $graphName -and ($Scopes -join ',') -eq 'Application.Read.All'
        }
        Should -Invoke Get-MgApplication -Times 1 -Exactly -ParameterFilter { $Filter -eq "displayName eq 'O''Brien'" -and $All }
        Should -Invoke Disconnect-MgGraph -Times 2 -Exactly
    }

    It 'rejects ambiguous names and closes the lookup session' {
        Mock Get-MgApplication { [pscustomobject]@{ AppId = 'one' }; [pscustomobject]@{ AppId = 'two' } }
        { & $script:helper -TenantId 'contoso' -AppDisplayName 'Reader' -CertificateThumbprint 'THUMB' } | Should -Throw '*Multiple apps*'
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
    }

    It 'previews a named app without a Graph lookup' {
        $preview = (& $script:helper -TenantId 'contoso' -AppDisplayName 'Reader' -CertificateThumbprint 'THUMB' -LeastPrivilege -WhatIf 6>&1) -join "`n"
        $preview | Should -Match 'Exchange\.ManageAsApp'
        Should -Invoke Connect-MgGraph -Times 0 -Exactly
    }

    It 'retains legacy certificate profile behavior without invoking neighboring helpers' {
        Mock Get-Item { [pscustomobject]@{ Subject = 'Test'; NotAfter = (Get-Date).AddDays(1) } } -ParameterFilter { $Path -like 'Cert:*' }
        $profilePath = "$TestDrive/.m365assess.json"
        Set-Content -LiteralPath $profilePath -Value '{"other":{"clientId":"previous"}}'
        $null = & $script:helper -TenantId 'contoso' -ClientId 'resolved-id' -AdminUpn 'admin@contoso.com' -CertificateThumbprint 'THUMB' -SkipGraph -SkipExchangeRbac -SkipComplianceRoles -Confirm:$false 6>$null
        $saved = Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json
        $saved.contoso.clientId | Should -Be 'resolved-id'
        $saved.contoso.thumbprint | Should -Be 'THUMB'
        $saved.contoso.appName | Should -Be 'Reader'
        $saved.other.clientId | Should -Be 'previous'
    }
}
