BeforeAll {
    # Stub Write-AssessmentLog so the helper can call it without the orchestrator scope.
    function Write-AssessmentLog { param($Level, $Message, $Section) }
    . (Join-Path $PSScriptRoot '../../src/M365-Assess/Orchestrator/Test-GraphPermissions.ps1')
}

Describe 'Write-PermissionDeficitsFile (#812 B2 followup)' {
    BeforeEach {
        $script:folder = Join-Path $TestDrive 'Assessment_test'
        New-Item -Path $script:folder -ItemType Directory -Force | Out-Null
    }

    It 'writes _PermissionDeficits.json with the documented schema' {
        $perSection = @{
            Identity = @('Policy.Read.All', 'Reports.Read.All')
            Email    = @()
        }
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'AppOnly' `
            -ActiveSections @('Identity', 'Email') `
            -RequiredRoles @('Policy.Read.All', 'Reports.Read.All') `
            -GrantedRoles @('Policy.Read.All') `
            -MissingByRole @('Reports.Read.All') `
            -PerSection $perSection

        $jsonPath = Join-Path $script:folder '_PermissionDeficits.json'
        $jsonPath | Should -Exist
        $payload = Get-Content $jsonPath -Raw | ConvertFrom-Json
        $payload.schemaVersion | Should -Be '1.0'
        $payload.authMode      | Should -Be 'AppOnly'
        $payload.missing       | Should -Contain 'Reports.Read.All'
        $payload.sections.Identity.ok      | Should -BeFalse
        $payload.sections.Identity.missing | Should -Contain 'Reports.Read.All'
        $payload.sections.Email.ok         | Should -BeTrue
    }

    It 'records ok=true for every section when nothing is missing' {
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'Delegated' `
            -ActiveSections @('Identity') `
            -RequiredRoles @('Policy.Read.All') `
            -GrantedRoles @('Policy.Read.All') `
            -MissingByRole @() `
            -PerSection @{ Identity = @('Policy.Read.All') }

        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.sections.Identity.ok | Should -BeTrue
    }

    It 'records the auth mode (Delegated vs AppOnly)' {
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'Delegated' `
            -ActiveSections @('Identity') -RequiredRoles @() -GrantedRoles @() -MissingByRole @() `
            -PerSection @{ Identity = @() }
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.authMode | Should -Be 'Delegated'
    }

    It 'records Entra roles per section and fails a section missing one' {
        $roles = [PSCustomObject]@{
            Checked = $true
            Roles   = @(
                [PSCustomObject]@{ Name = 'Global Reader'; Assigned = $false; Sections = @('Email') }
                [PSCustomObject]@{ Name = 'Security Reader'; Assigned = $true; Sections = @('Security') }
            )
        }
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'AppOnly' `
            -ActiveSections @('Email', 'Security') -RequiredRoles @() -GrantedRoles @() -MissingByRole @() `
            -PerSection @{} -DirectoryRoles $roles
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.directoryRoles.checked | Should -BeTrue
        @($payload.directoryRoles.roles).Count | Should -Be 2
        $payload.sections.Email.roles.missing | Should -Be 'Global Reader'
        $payload.sections.Email.ok | Should -BeFalse
        $payload.sections.Security.roles.required | Should -Be 'Security Reader'
        $payload.sections.Security.ok | Should -BeTrue
    }

    It 'notes that a delegated run does not check the account roles' {
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'Delegated' `
            -ActiveSections @('Email') -RequiredRoles @() -GrantedRoles @() -MissingByRole @() -PerSection @{}
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.directoryRoles.checked | Should -BeFalse
        $payload.directoryRoles.note | Should -Match 'Delegated'
    }
}

Describe 'Update-PermissionDeficitsAccess' {
    BeforeEach {
        $script:folder = Join-Path $TestDrive ('Assessment_' + [guid]::NewGuid())
        New-Item -Path $script:folder -ItemType Directory -Force | Out-Null
        $script:serviceMap = @{ Identity = @('Graph'); Email = @('ExchangeOnline'); Security = @('Graph', 'ExchangeOnline', 'Purview'); PowerBI = @() }
    }

    It 'adds service sign-ins and fails the sections whose sign-in failed' {
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'AppOnly' `
            -ActiveSections @('Identity', 'Email') -RequiredRoles @('User.Read.All') -GrantedRoles @('User.Read.All') `
            -MissingByRole @() -PerSection @{ Identity = @('User.Read.All') }
        Update-PermissionDeficitsAccess -OutputFolder $script:folder -ActiveSections @('Identity', 'Email') `
            -SectionServiceMap $script:serviceMap -ServiceSignIns ([ordered]@{ Graph = 'Connected'; ExchangeOnline = 'Failed' })
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.sections.Email.services[0].status | Should -Be 'Failed'
        $payload.sections.Email.ok | Should -BeFalse
        $payload.sections.Identity.ok | Should -BeTrue
        ($payload.services | Where-Object name -eq 'ExchangeOnline').sections | Should -Be 'Email'
        $payload.required | Should -Be 'User.Read.All'
    }

    It 'lists tenant-side requirements the tool cannot verify' {
        Write-PermissionDeficitsFile -OutputFolder $script:folder -AuthMode 'AppOnly' `
            -ActiveSections @('PowerBI') -RequiredRoles @() -GrantedRoles @() -MissingByRole @() -PerSection @{}
        Update-PermissionDeficitsAccess -OutputFolder $script:folder -ActiveSections @('PowerBI') -SectionServiceMap $script:serviceMap
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.sections.PowerBI.prerequisites | Should -Match 'read-only admin APIs'
        $payload.sections.PowerBI.ok | Should -BeTrue
    }

    It 'creates the file when Graph never connected' {
        $roles = [PSCustomObject]@{ Checked = $false; Roles = @([PSCustomObject]@{ Name = 'Global Reader'; Assigned = $null; Sections = @('Email') }) }
        Update-PermissionDeficitsAccess -OutputFolder $script:folder -ActiveSections @('Email') -SectionServiceMap $script:serviceMap `
            -ServiceSignIns @{ ExchangeOnline = 'Failed' } -AuthMode 'AppOnly' -DirectoryRoles $roles
        $payload = Get-Content (Join-Path $script:folder '_PermissionDeficits.json') -Raw | ConvertFrom-Json
        $payload.authMode | Should -Be 'AppOnly'
        $payload.required | Should -BeNullOrEmpty
        $payload.directoryRoles.checked | Should -BeFalse
        $payload.sections.Email.ok | Should -BeFalse
    }
}
