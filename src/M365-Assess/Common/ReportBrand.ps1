<#
.SYNOPSIS
    Tints white label reports with a company's brand colors.
.DESCRIPTION
    The first -BrandColor value fills the header, becomes the accent for links, buttons and
    selections, and gives the backgrounds and borders its hue. The others form a band under
    the header, and the second also colors the Export button.
    Result colors (Fail, Warning, Pass, Review) and the high contrast theme never change.

    Tinted neutrals keep the luminance of the color they replace, so every contrast ratio
    in the original theme still holds. The accent is moved lighter or darker only as far as
    readable text needs.
#>

function ConvertTo-RgbChannel {
    <#
    .SYNOPSIS
        Returns the red, green and blue values (0-255) of a hex color.
    .PARAMETER Color
        '#RGB' or '#RRGGBB'.
    .EXAMPLE
        ConvertTo-RgbChannel -Color '#0078d4'
    #>
    [CmdletBinding()]
    [OutputType([int[]])]
    param(
        [Parameter(Mandatory)]
        [string]$Color
    )

    $hex = $Color.TrimStart('#')
    if ($hex.Length -eq 3) { $hex = $hex -replace '(.)', '$1$1' }
    0, 2, 4 | ForEach-Object { [Convert]::ToInt32($hex.Substring($_, 2), 16) }
}

function Get-ColorLuminance {
    <#
    .SYNOPSIS
        Returns the WCAG relative luminance of a hex color.
    .PARAMETER Color
        '#RGB' or '#RRGGBB'.
    .EXAMPLE
        Get-ColorLuminance -Color '#ffffff'
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [Parameter(Mandatory)]
        [string]$Color
    )

    $r, $g, $b = ConvertTo-RgbChannel -Color $Color | ForEach-Object {
        $value = $_ / 255
        if ($value -le 0.04045) { $value / 12.92 } else { [Math]::Pow(($value + 0.055) / 1.055, 2.4) }
    }
    0.2126 * $r + 0.7152 * $g + 0.0722 * $b
}

function Get-ColorContrast {
    <#
    .SYNOPSIS
        Returns the WCAG contrast ratio of two hex colors, from 1 to 21.
    .PARAMETER First
        One color.
    .PARAMETER Second
        The other color.
    .EXAMPLE
        Get-ColorContrast -First '#ffffff' -Second '#0078d4'
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [Parameter(Mandatory)]
        [string]$First,

        [Parameter(Mandatory)]
        [string]$Second
    )

    $low, $high = @((Get-ColorLuminance -Color $First), (Get-ColorLuminance -Color $Second)) | Sort-Object
    ($high + 0.05) / ($low + 0.05)
}

function Get-ColorHsl {
    <#
    .SYNOPSIS
        Returns the hue (0-360), saturation and lightness (0-1) of a hex color.
    .PARAMETER Color
        '#RGB' or '#RRGGBB'.
    .EXAMPLE
        Get-ColorHsl -Color '#0078d4'
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$Color
    )

    $r, $g, $b = ConvertTo-RgbChannel -Color $Color | ForEach-Object { $_ / 255 }
    $max = [Math]::Max($r, [Math]::Max($g, $b))
    $min = [Math]::Min($r, [Math]::Min($g, $b))
    $range = $max - $min
    $light = ($max + $min) / 2
    $hue = 0
    $saturation = 0
    if ($range -gt 0) {
        $saturation = $range / (1 - [Math]::Abs(2 * $light - 1))
        $hue = 60 * $(if ($max -eq $r) { ($g - $b) / $range } elseif ($max -eq $g) { ($b - $r) / $range + 2 } else { ($r - $g) / $range + 4 })
        if ($hue -lt 0) { $hue += 360 }
    }
    @{ Hue = $hue; Saturation = $saturation; Lightness = $light }
}

function ConvertFrom-ColorHsl {
    <#
    .SYNOPSIS
        Returns the hex color for a hue, saturation and lightness.
    .PARAMETER Hue
        0 to 360.
    .PARAMETER Saturation
        0 to 1.
    .PARAMETER Lightness
        0 to 1.
    .EXAMPLE
        ConvertFrom-ColorHsl -Hue 206 -Saturation 1 -Lightness 0.42
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [double]$Hue,
        [double]$Saturation,
        [double]$Lightness
    )

    $spread = $Saturation * [Math]::Min($Lightness, 1 - $Lightness)
    $channels = 0, 8, 4 | ForEach-Object {
        $k = ($_ + $Hue / 30) % 12
        [int][Math]::Round(255 * ($Lightness - $spread * [Math]::Max(-1, [Math]::Min([Math]::Min($k - 3, 9 - $k), 1))))
    }
    '#{0:x2}{1:x2}{2:x2}' -f $channels
}

function Get-TintedColor {
    <#
    .SYNOPSIS
        Gives a color the brand hue without changing how light it looks.
    .DESCRIPTION
        The result has the luminance of the original, so its contrast with any other color
        stays the same. A gray brand color gives gray neutrals.
    .PARAMETER Color
        The theme color to tint.
    .PARAMETER Brand
        The brand color that supplies the hue.
    .PARAMETER Strong
        Use up to twice the brand color's own saturation, for near-white backgrounds
        where the original's would hardly show.
    .EXAMPLE
        Get-TintedColor -Color '#f7f9f9' -Brand '#0078d4'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Color,

        [Parameter(Mandatory)]
        [string]$Brand,

        [switch]$Strong
    )

    $target = Get-ColorLuminance -Color $Color
    $brandHsl = Get-ColorHsl -Color $Brand
    $saturation = if ($Strong) { [Math]::Min(2 * $brandHsl.Saturation, 1.0) }
    else { [Math]::Min((Get-ColorHsl -Color $Color).Saturation, $brandHsl.Saturation) }
    $low = 0.0
    $high = 1.0
    foreach ($step in 1..12) {
        $middle = ($low + $high) / 2
        $candidate = ConvertFrom-ColorHsl -Hue $brandHsl.Hue -Saturation $saturation -Lightness $middle
        if ((Get-ColorLuminance -Color $candidate) -lt $target) { $low = $middle } else { $high = $middle }
    }
    ConvertFrom-ColorHsl -Hue $brandHsl.Hue -Saturation $saturation -Lightness $high
}

function Get-ReadableAccent {
    <#
    .SYNOPSIS
        Returns the brand color, moved only as far as text on every surface needs.
    .PARAMETER Brand
        The brand color.
    .PARAMETER Surface
        Backgrounds that accent-colored text appears on.
    .PARAMETER Dark
        The surfaces are dark, so move toward white rather than black.
    .EXAMPLE
        Get-ReadableAccent -Brand '#ffb900' -Surface '#ffffff', '#f2f7f6'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Brand,

        [Parameter(Mandatory)]
        [string[]]$Surface,

        [switch]$Dark
    )

    $hsl = Get-ColorHsl -Color $Brand
    $accent = $Brand
    $lightness = $hsl.Lightness
    $step = if ($Dark) { 0.01 } else { -0.01 }
    # WCAG AA for text is 4.5:1.
    while ($Surface.Where({ (Get-ColorContrast -First $accent -Second $_) -lt 4.5 }, 'First')) {
        $lightness = [Math]::Clamp($lightness + $step, 0.0, 1.0)
        $accent = ConvertFrom-ColorHsl -Hue $hsl.Hue -Saturation $hsl.Saturation -Lightness $lightness
        if ($lightness -le 0 -or $lightness -ge 1) { break }
    }
    $accent
}

function Resolve-ReportBrandColor {
    <#
    .SYNOPSIS
        Checks -BrandColor values and returns them as '#rrggbb'.
    .PARAMETER Color
        One to four hex colors. The '#' is optional, because an unquoted # starts a comment.
    .PARAMETER WhiteLabel
        Whether the report is white label. The regular report keeps its own colors.
    .PARAMETER ReportMode
        The previous (Legacy) renderer has its own themes.
    .EXAMPLE
        Resolve-ReportBrandColor -Color '#0078D4', '#FFB900' -WhiteLabel
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string[]]$Color,

        [switch]$WhiteLabel,

        [string]$ReportMode = 'Full'
    )

    if (-not $WhiteLabel) { throw '-BrandColor needs -WhiteLabel. Reports without -WhiteLabel keep the M365 Assess colors.' }
    if ($ReportMode -eq 'Legacy') { throw '-BrandColor requires Full or Lightweight report mode.' }
    if ($Color.Count -gt 4) { throw '-BrandColor takes up to four colors.' }
    foreach ($value in $Color) {
        if ($value -notmatch '^#?([0-9a-f]{3}|[0-9a-f]{6})\z') { throw "Not a hex color: '$value'. Use quoted values such as '#0078D4'." }
        '#{0:x2}{1:x2}{2:x2}' -f @(ConvertTo-RgbChannel -Color $value)
    }
}

function Get-TextOnColor {
    <#
    .SYNOPSIS
        Returns white or black, whichever reads better on a color. Always 4.5:1 or more.
    .PARAMETER Color
        The background.
    .EXAMPLE
        Get-TextOnColor -Color '#ffb900'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Color
    )

    if ((Get-ColorContrast -First $Color -Second '#ffffff') -ge 4.5) { '#ffffff' } else { '#000000' }
}

function Get-BrandHeaderCss {
    <#
    .SYNOPSIS
        Returns the rules for a header filled with the first brand color.
    .DESCRIPTION
        Dialogs open inside the header element, so the rules name the header's own parts
        and never change a theme variable there. Print keeps the plain header.
    .PARAMETER Color
        Colors from Resolve-ReportBrandColor.
    .PARAMETER Page
        Selector for the themes that take brand colors.
    .EXAMPLE
        Get-BrandHeaderCss -Color '#0078d4', '#ffb900' -Page ':root'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string[]]$Color,

        [Parameter(Mandatory)]
        [string]$Page
    )

    $brand = $Color[0]
    $text = Get-TextOnColor -Color $brand
    # The Export button takes the second color when it stands out from the header.
    $button = $text
    $buttonText = $brand
    if ($Color.Count -gt 1 -and (Get-ColorContrast -First $brand -Second $Color[1]) -ge 2) {
        $button = $Color[1]
        $buttonText = Get-TextOnColor -Color $button
    }
    # The entries on the bar. The list that a menu opens has a panel of its own and keeps the page colors.
    $entry = ':is(.nav-layout>nav>a,.nav-menu>button)'
    $rules = @(
        "$Page .masthead{background:$brand;border-bottom:0}"
        "$Page .nav-layout>.brand,$Page $entry,$Page ${entry}:is(:hover,[aria-current]),$Page .shell-tools>.icon-button{color:$text}"
        "$Page ${entry}:hover{text-decoration:underline;text-underline-offset:.35em}"
        "$Page ${entry}[aria-current]::after{height:4px;bottom:0}"
        "$Page .shell-tools>.icon-button:is(:hover,[aria-current]){background:color-mix(in srgb,$text 16%,$brand);color:$text}"
        "$Page .shell-tools>.icon-button kbd{background:none;border:1px solid;color:inherit}"
        "$Page .shell-tools>.btn.primary{background:$button;border-color:$button;color:$buttonText}"
        "$Page :is(.nav-layout>nav>a,.nav-menu>button,.shell-tools>*):focus-visible{outline-color:$text}"
        "$Page .brief-lead{background:linear-gradient(115deg,var(--highlight),var(--panel) 68%);border-top:4px solid $($Color[-1 + [Math]::Min(2, $Color.Count)])}"
    )
    if ($Color.Count -gt 1) {
        $band = @($Color | Select-Object -Skip 1)
        $share = 100 / $band.Count
        $stops = for ($i = 0; $i -lt $band.Count; $i++) {
            [string]::Format([cultureinfo]::InvariantCulture, '{0} {1:0.##}% {2:0.##}%', $band[$i], ($i * $share), (($i + 1) * $share))
        }
        # An open menu starts below the band.
        $rules += "$Page .nav-menu>ul{top:calc(100% + 10px)}"
        $rules += "$Page .masthead::after{content:`"`";display:block;height:6px;background:linear-gradient(90deg,$($stops -join ','))}"
    }
    "@media screen{`n$($rules -join "`n")`n}`n"
}

function Get-ReportBrandCss {
    <#
    .SYNOPSIS
        Returns the style rules that apply brand colors to a report.
    .DESCRIPTION
        Reads the theme's own light and dark colors from the report style sheet, so the two
        cannot drift apart. Put the result before that style sheet: its high contrast and
        print rules must keep the last word.
    .PARAMETER Color
        Colors from Resolve-ReportBrandColor.
    .PARAMETER StyleSheet
        Text of report-candidate.css.
    .EXAMPLE
        Get-ReportBrandCss -Color '#0078d4' -StyleSheet (Get-Content './report-candidate.css' -Raw)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string[]]$Color,

        [Parameter(Mandatory)]
        [string]$StyleSheet
    )

    $brand = $Color[0]
    $light = @{}
    $dark = @{}
    $neutrals = 'bg', 'panel', 'soft', 'highlight', 'ink', 'sub', 'muted', 'line', 'rule', 'on-accent'
    foreach ($name in $neutrals + 'bad' + 'warn') {
        if ($StyleSheet -notmatch "--$name\s*:\s*light-dark\(\s*(#[0-9a-fA-F]{3,6})\s*,\s*(#[0-9a-fA-F]{3,6})\s*\)") {
            throw "The report style sheet has no light and dark value for --$name."
        }
        $light[$name] = $Matches[1]
        $dark[$name] = $Matches[2]
    }

    # The accent also marks links and selections, so it should not read as a result.
    $brandHsl = Get-ColorHsl -Color $brand
    foreach ($result in @{ Name = 'bad'; Label = 'Fail' }, @{ Name = 'warn'; Label = 'Warning' }) {
        $distance = [Math]::Abs($brandHsl.Hue - (Get-ColorHsl -Color $light[$result.Name]).Hue)
        if ($brandHsl.Saturation -gt 0.25 -and [Math]::Min($distance, 360 - $distance) -lt 18) {
            Write-Warning "The first brand color ($brand) is close to the report's $($result.Label) color. List another brand color first to keep links and results easy to tell apart."
        }
    }

    foreach ($name in $neutrals) {
        $light[$name] = Get-TintedColor -Color $light[$name] -Brand $brand -Strong:($name -in 'bg', 'soft', 'highlight', 'line', 'rule')
        $dark[$name] = Get-TintedColor -Color $dark[$name] -Brand $brand
    }
    $surfaces = 'bg', 'panel', 'soft', 'highlight'
    $light.accent = Get-ReadableAccent -Brand $brand -Surface $light[$surfaces]
    $dark.accent = Get-ReadableAccent -Brand $brand -Surface $dark[$surfaces] -Dark

    $rules = foreach ($name in $neutrals + 'accent') { "--${name}:light-dark($($light[$name]),$($dark[$name]))" }
    # Plain values for the one-page summary, which is its own light document.
    $rules += "--brand-accent:$($light.accent)", "--brand-soft:$($light.soft)"
    $page = ':root:not([data-mode=contrast])'
    "$page{$($rules -join ';')}`n$(Get-BrandHeaderCss -Color $Color -Page $page)"
}
