BeforeAll {
    $script:src = "$PSScriptRoot/../../src/M365-Assess"
    . "$src/Common/ReportBrand.ps1"
    . "$src/Common/Get-ReportTemplate.ps1"
    $script:css = Get-Content "$src/assets/report-candidate.css" -Raw

    function Get-ThemeColor {
        param([string]$Text, [string]$Name, [int]$Side)
        $null = $Text -match "--$Name\s*:\s*light-dark\(\s*(#\w+)\s*,\s*(#\w+)\s*\)"
        $Matches[$Side]
    }
}

Describe 'Resolve-ReportBrandColor' {
    It 'normalizes short, bare and uppercase values' {
        Resolve-ReportBrandColor -Color '#0AF', '0078D4' -WhiteLabel | Should -Be '#00aaff', '#0078d4'
    }

    It 'rejects <_>' -ForEach '', 'blue', '#12345', '#0078d4;}', "#0078d4`n" {
        { Resolve-ReportBrandColor -Color $_ -WhiteLabel } | Should -Throw '*Not a hex color*'
    }

    It 'explains too many colors, a missing -WhiteLabel and Legacy mode' {
        { Resolve-ReportBrandColor -Color (@('#000') * 5) -WhiteLabel } | Should -Throw '*up to four*'
        { Resolve-ReportBrandColor -Color '#000' } | Should -Throw '*needs -WhiteLabel*'
        { Resolve-ReportBrandColor -Color '#000' -WhiteLabel -ReportMode Legacy } | Should -Throw '*Full or Lightweight*'
    }
}

Describe 'Get-ReportBrandCss' {
    It 'keeps text readable with <_> in light and dark' -ForEach '#0078d4', '#ffb900', '#000000', '#ffffff', '#808080', '#e81123', '#00ff00', '#0000ff', '#ff00ff' {
        $brand = Get-ReportBrandCss -Color $_ -StyleSheet $css -WarningAction SilentlyContinue
        foreach ($side in 1, 2) {
            $accent = Get-ThemeColor $brand 'accent' $side
            foreach ($surface in 'bg', 'panel', 'soft', 'highlight') {
                $old = Get-ThemeColor $css $surface $side
                $new = Get-ThemeColor $brand $surface $side
                Get-ColorContrast $accent $new | Should -BeGreaterOrEqual 4.5
                foreach ($text in 'ink', 'sub', 'muted') {
                    $before = Get-ColorContrast (Get-ThemeColor $css $text $side) $old
                    Get-ColorContrast (Get-ThemeColor $brand $text $side) $new | Should -BeGreaterOrEqual ([Math]::Min(4.5, $before * 0.97))
                }
                foreach ($result in 'good', 'bad', 'warn', 'review') {
                    $color = Get-ThemeColor $css $result $side
                    Get-ColorContrast $color $new | Should -BeGreaterOrEqual ([Math]::Min(4.5, (Get-ColorContrast $color $old) * 0.97))
                }
            }
            Get-ColorContrast $accent (Get-ThemeColor $brand 'on-accent' $side) | Should -BeGreaterOrEqual 4.5
        }
    }

    It 'uses a readable brand color as it is and puts the others in the band' {
        $brand = Get-ReportBrandCss -Color '#243a5e', '#ffb900', '#0078d4' -StyleSheet $css
        Get-ThemeColor $brand 'accent' 1 | Should -Be '#243a5e'
        $brand | Should -Match ([regex]::Escape('#ffb900 0% 50%,#0078d4 50% 100%'))
    }

    It 'leaves result colors and the high contrast theme alone' {
        $brand = Get-ReportBrandCss -Color '#0078d4' -StyleSheet $css
        $brand | Should -Not -Match '--(good|bad|warn|review|focus):'
        ($brand.Trim() -split "`n") -notmatch '^(@media screen\{|\})$' | Should -Match '^:root:not\(\[data-mode=contrast\]\)'
    }

    It 'keeps header text and the Export button readable with <First> and <Second>' -ForEach @(
        @{ First = '#0078d4'; Second = '#ffb900'; Button = '#ffb900' }
        @{ First = '#ffb900'; Second = '#ffffff'; Button = '#000000' }
        @{ First = '#808080'; Second = '#777777'; Button = '#000000' }
        @{ First = '#ffffff'; Second = '#243a5e'; Button = '#243a5e' }
    ) {
        $header = Get-BrandHeaderCss -Color $First, $Second -Page ':root'
        $header -match '\.shell-tools>\.icon-button\{color:(#\w+)\}' | Should -BeTrue
        Get-ColorContrast $First $Matches[1] | Should -BeGreaterOrEqual 4.5
        $header -match '\.primary\{background:(#\w+);border-color:#\w+;color:(#\w+)\}' | Should -BeTrue
        $Matches[1] | Should -Be $Button
        Get-ColorContrast $Matches[1] $Matches[2] | Should -BeGreaterOrEqual 4.5
    }

    It 'has no band for a single color' {
        Get-BrandHeaderCss -Color '#0078d4' -Page ':root' | Should -Not -Match 'masthead::after'
    }

    It 'warns when <Color> could be mistaken for <Label>' -ForEach @(
        @{ Color = '#e81123'; Label = 'Fail' }
        @{ Color = '#f7941d'; Label = 'Warning' }
    ) {
        $null = Get-ReportBrandCss -Color $Color -StyleSheet $css -WarningVariable warned -WarningAction SilentlyContinue
        "$warned" | Should -BeLike "*report's $Label color*"
        $null = Get-ReportBrandCss -Color '#0078d4', $Color -StyleSheet $css -WarningVariable quiet -WarningAction SilentlyContinue
        $quiet | Should -BeNullOrEmpty
    }
}

Describe 'Get-ReportTemplate -BrandColor' {
    It 'adds the brand rules before the style sheet, and only when asked' {
        $json = 'window.REPORT_DATA = {"whiteLabel":true};'
        $html = Get-ReportTemplate -ReportDataJson $json -Candidate -WhiteLabel -BrandColor '#0078d4', '#ffb900'
        $html.IndexOf('.masthead::after{') | Should -BeGreaterThan 0
        $html.IndexOf('.masthead::after{') | Should -BeLessThan $html.IndexOf('color-scheme: light;')
        Get-ReportTemplate -ReportDataJson $json -Candidate -WhiteLabel | Should -Not -Match '\.masthead::after\{'
    }
}
