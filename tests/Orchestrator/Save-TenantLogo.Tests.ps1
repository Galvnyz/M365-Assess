BeforeAll {
    $script:src = "$PSScriptRoot/../../src/M365-Assess"
    . "$src/Orchestrator/Save-TenantLogo.ps1"
    . "$src/Common/TenantLogo.ps1"
    # The real function dot-sources the Graph wrapper, so stub the SDK call below it.
    function global:Invoke-MgGraphRequest { param($Uri, $Method, $OutputFilePath) }
    $script:png = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2)
    $script:jpg = [byte[]](0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46, 1, 2)
    $script:tenant = '11111111-1111-1111-1111-111111111111'
}

AfterAll {
    Remove-Item -Path 'Function:\Invoke-MgGraphRequest' -ErrorAction SilentlyContinue
}

Describe 'Save-TenantLogo' {
    BeforeEach {
        $script:folder = (New-Item -Path (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory).FullName
    }

    It 'saves the square logo without asking for the banner' {
        Mock Invoke-MgGraphRequest { [IO.File]::WriteAllBytes($OutputFilePath, $png) }
        $path = Save-TenantLogo -TenantId $tenant -OutputFolder $folder
        Split-Path -Leaf $path | Should -Be '_Tenant-Logo.png'
        Get-TenantLogoDataUri -AssessmentFolder $folder | Should -Be "data:image/png;base64,$([Convert]::ToBase64String($png))"
        Should -Invoke Invoke-MgGraphRequest -Times 1 -Exactly -ParameterFilter {
            $Uri -eq "/v1.0/organization/$tenant/branding/localizations/default/squareLogo" -and $Method -eq 'GET'
        }
    }

    It 'falls back to the banner logo when the square one is empty' {
        Mock Invoke-MgGraphRequest {
            if ($Uri -like '*/bannerLogo') { [IO.File]::WriteAllBytes($OutputFilePath, $jpg) }
        }
        Split-Path -Leaf (Save-TenantLogo -TenantId $tenant -OutputFolder $folder) | Should -Be '_Tenant-Logo.jpg'
        Get-TenantLogoDataUri -AssessmentFolder $folder | Should -Match '^data:image/jpeg;base64,'
    }

    It 'returns nothing and does not warn when branding is missing or denied' -ForEach @('404 NotFound', '403 Forbidden') {
        $message = $_
        Mock Invoke-MgGraphRequest { throw $message }
        $output = Save-TenantLogo -TenantId $tenant -OutputFolder $folder 3>&1
        $output | Should -BeNullOrEmpty
        Get-ChildItem -LiteralPath $folder | Should -BeNullOrEmpty
    }

    It 'rejects content that is not a PNG or JPEG' {
        Mock Invoke-MgGraphRequest { '<svg onload="alert(1)"></svg>' | Set-Content -LiteralPath $OutputFilePath }
        Save-TenantLogo -TenantId $tenant -OutputFolder $folder | Should -BeNullOrEmpty
        '<svg></svg>' | Set-Content "$folder/_Tenant-Logo.png"
        Get-TenantLogoDataUri -AssessmentFolder $folder | Should -BeNullOrEmpty
    }
}
