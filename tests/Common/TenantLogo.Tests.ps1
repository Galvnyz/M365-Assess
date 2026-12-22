BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/TenantLogo.ps1"
    $script:svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 1"></svg>'
}

Describe 'Resolve-ReportLogo' {
    It 'accepts an SVG behind <Name>' -ForEach @(
        @{ Name = 'nothing'; Before = '' }
        @{ Name = 'an XML declaration and a comment'; Before = "<?xml version=`"1.0`"?>`n<!-- Drawing tool -->`n" }
        @{ Name = 'a DOCTYPE with entities'; Before = "<!DOCTYPE svg PUBLIC `"x`" `"y`" [`n<!ENTITY a `"b`">`n]>`n" }
    ) {
        $path = Join-Path $TestDrive 'logo.svg'
        "$Before$svg" | Set-Content -LiteralPath $path -Encoding utf8BOM
        Resolve-ReportLogo -Path $path -WhiteLabel | Should -Be (Get-Item $path).FullName
        ConvertTo-LogoDataUri -Path $path | Should -Match '^data:image/svg\+xml;base64,'
    }

    It 'returns a full path for a relative one' {
        $svg | Set-Content (Join-Path $TestDrive 'relative.svg')
        Push-Location $TestDrive
        try { [IO.Path]::IsPathRooted((Resolve-ReportLogo -Path 'relative.svg' -WhiteLabel)) | Should -BeTrue }
        finally { Pop-Location }
    }

    It 'rejects <Content>' -ForEach @(
        @{ Content = '<html><svg xmlns="http://www.w3.org/2000/svg"/></html>' }
        @{ Content = '<svg viewBox="0 0 4 1"></svg>' }
        @{ Content = 'plain text' }
    ) {
        $path = Join-Path $TestDrive 'bad.svg'
        $Content | Set-Content -LiteralPath $path
        { Resolve-ReportLogo -Path $path -WhiteLabel } | Should -Throw '*must be an SVG, PNG or JPEG*'
    }

    It 'explains a missing or oversized file, a missing -WhiteLabel and Legacy mode' {
        $path = Join-Path $TestDrive 'good.svg'
        $svg | Set-Content -LiteralPath $path
        { Resolve-ReportLogo -Path "$TestDrive/none.svg" -WhiteLabel } | Should -Throw '*not found*'
        { Resolve-ReportLogo -Path $TestDrive -WhiteLabel } | Should -Throw '*not found*'
        { Resolve-ReportLogo -Path $path } | Should -Throw '*needs -WhiteLabel*'
        { Resolve-ReportLogo -Path $path -WhiteLabel -ReportMode Legacy } | Should -Throw '*Full or Lightweight*'
        "$svg$(' ' * 1MB)" | Set-Content -LiteralPath $path
        { Resolve-ReportLogo -Path $path -WhiteLabel } | Should -Throw '*larger than 1 MB*'
    }
}
