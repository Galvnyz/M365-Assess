function Get-ReportTemplate {
    <#
    .SYNOPSIS
        Produces a self-contained HTML report document from REPORT_DATA JSON.
    .DESCRIPTION
        Inlines the React 18 production build, compiled report-app.js, CSS theme files,
        and window.REPORT_DATA JSON into a single HTML file with no external dependencies.
        The file is fully offline-capable and can be opened without a web server.
    .PARAMETER ReportDataJson
        The full window.REPORT_DATA = {...}; assignment string produced by Build-ReportDataJson.
    .PARAMETER ReportTitle
        Text for the HTML <title> element. Defaults to 'M365 Security Assessment'.
    .PARAMETER DefaultMode
        Color mode the report opens in. 'system' follows the viewer's light or dark
        setting and needs -Candidate; the original renderer has no system mode.
    .PARAMETER Candidate
        Inline only the experimental renderer for offline review.
    .PARAMETER WhiteLabel
        Omit the candidate brand and embedded icon entirely.
    .PARAMETER BrandColor
        Colors from Resolve-ReportBrandColor that tint a candidate report.
    .EXAMPLE
        $json = Build-ReportDataJson -AllFindings $findings -SectionData $sectionData -RegistryData $registry
        $html = Get-ReportTemplate -ReportDataJson $json -ReportTitle 'Contoso Assessment'
        Set-Content -Path .\report.html -Value $html -Encoding UTF8
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ReportDataJson,

        [Parameter()]
        [string]$ReportTitle = 'M365 Security Assessment',

        [Parameter()]
        [ValidateSet('neon', 'console', 'saas', 'high-contrast')]
        [string]$DefaultTheme = 'neon',

        [Parameter()]
        [ValidateSet('dark', 'light', 'system')]
        [string]$DefaultMode = 'dark',

        [Parameter()]
        [ValidateSet('compact', 'comfort')]
        [string]$DefaultDensity = 'compact',

        [switch]$Candidate,

        [switch]$WhiteLabel,

        [string[]]$BrandColor
    )

    $assetsDir = Join-Path -Path $PSScriptRoot -ChildPath '../assets'

    if ($Candidate) {
        $themesCss = ''
        $shellCss = (Get-Content -Path (Join-Path $assetsDir 'report-candidate.css') -Raw -ErrorAction Stop) -replace '</style>', '<\/style>'
        if ($BrandColor) {
            . (Join-Path -Path $PSScriptRoot -ChildPath 'ReportBrand.ps1')
            $shellCss = (Get-ReportBrandCss -Color $BrandColor -StyleSheet $shellCss) + $shellCss
        }
        $appJs = (Get-Content -Path (Join-Path $assetsDir 'report-candidate.js') -Raw -ErrorAction Stop) -replace '</script>', '<\/script>'
        $antiFouc = (Get-Content -Path (Join-Path $assetsDir 'report-appearance.js') -Raw -ErrorAction Stop) -replace '</script>', '<\/script>'
    }
    else {
        $themesCss  = (Get-Content -Path (Join-Path $assetsDir 'report-themes.css')             -Raw -ErrorAction Stop) -replace '</style>',  '<\/style>'
        $shellCss   = (Get-Content -Path (Join-Path $assetsDir 'report-shell.css')              -Raw -ErrorAction Stop) -replace '</style>',  '<\/style>'
        $appJs      = (Get-Content -Path (Join-Path $assetsDir 'report-app.js')                 -Raw -ErrorAction Stop) -replace '</script>', '<\/script>'

        # Derive the JS theme allowlist from this function's own ValidateSet — single source of truth.
        # Adding a new theme to [ValidateSet] above automatically updates the anti-FOUC block.
        $themeValidSet = $MyInvocation.MyCommand.Parameters['DefaultTheme'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }
        $jsThemeList = ($themeValidSet.ValidValues | ForEach-Object { "'$_'" }) -join ','

        # Anti-FOUC inline script: reads localStorage, validates against known values,
        # falls back to the baked-in default. Runs synchronously before first paint.
        $antiFouc = "(function(){try{var v=[$jsThemeList];" +
                    "var e=document.documentElement;" +
                    "var t=localStorage.getItem('m365-theme');" +
                    "var m=localStorage.getItem('m365-mode');" +
                    "var d=localStorage.getItem('m365-density');" +
                    "if(v.indexOf(t)<0)t='$DefaultTheme';" +
                    "if(m!=='dark'&&m!=='light')m='$DefaultMode';" +
                    "if(d!=='compact'&&d!=='comfort')d='$DefaultDensity';" +
                    "e.dataset.theme=t;e.dataset.mode=m;e.dataset.density=d;" +
                    "}catch(err){}})();"
    }
    $reactJs    = (Get-Content -Path (Join-Path $assetsDir 'react.production.min.js')       -Raw -ErrorAction Stop) -replace '</script>', '<\/script>'
    $reactDomJs = (Get-Content -Path (Join-Path $assetsDir 'react-dom.production.min.js')   -Raw -ErrorAction Stop) -replace '</script>', '<\/script>'

    # Use StringBuilder so JS/CSS content is appended as .NET strings — never PS-interpolated
    $sb = [System.Text.StringBuilder]::new(2097152) # 2 MB initial capacity

    $null = $sb.AppendLine('<!DOCTYPE html>')
    $candidateAttribute = if ($Candidate) { ' lang="en" data-report-candidate' } else { '' }
    $null = $sb.AppendLine("<html$candidateAttribute data-theme=`"$DefaultTheme`" data-mode=`"$DefaultMode`" data-density=`"$DefaultDensity`">")
    $null = $sb.AppendLine('<head>')
    $null = $sb.AppendLine('<meta charset="UTF-8">')
    $null = $sb.AppendLine('<meta name="viewport" content="width=device-width,initial-scale=1.0">')
    $null = $sb.AppendLine("<title>$([System.Web.HttpUtility]::HtmlEncode($ReportTitle))</title>")
    if ($Candidate -and -not $WhiteLabel) {
        # The generator passes -WhiteLabel. Also honor it in direct calls with just REPORT_DATA.
        $hideBrand = $false
        if (-not $PSBoundParameters.ContainsKey('WhiteLabel')) {
            $payload = $ReportDataJson -replace '^\s*window\.REPORT_DATA\s*=\s*', '' -replace ';\s*$', ''
            $hideBrand = (ConvertFrom-Json -InputObject $payload -AsHashtable)['whiteLabel']
        }
        if (-not $hideBrand) {
            $logoPath = Join-Path $assetsDir 'm365-assess-logo.svg'
            $icon = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($logoPath))
            $null = $sb.AppendLine("<link rel=`"icon`" href=`"data:image/svg+xml;base64,$icon`" data-brand=`"M365 Assess`">")
        }
    }
    $null = $sb.AppendLine("<script>$antiFouc</script>")
    $null = $sb.AppendLine('<style>')
    $null = $sb.Append($themesCss)
    $null = $sb.AppendLine()
    $null = $sb.Append($shellCss)
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('</style>')
    $null = $sb.AppendLine('</head>')
    $null = $sb.AppendLine('<body>')
    $null = $sb.AppendLine('<div id="root"></div>')
    $null = $sb.AppendLine('<script>')
    $null = $sb.Append($ReportDataJson)
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('</script>')
    $null = $sb.AppendLine('<script id="report-overrides">window.REPORT_OVERRIDES = null;</script>')
    $null = $sb.AppendLine('<script>')
    $null = $sb.Append($reactJs)
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('</script>')
    $null = $sb.AppendLine('<script>')
    $null = $sb.Append($reactDomJs)
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('</script>')
    $null = $sb.AppendLine('<script>')
    $null = $sb.Append($appJs)
    $null = $sb.AppendLine()
    $null = $sb.AppendLine('</script>')
    $null = $sb.AppendLine('</body>')
    $null = $sb.Append('</html>')

    return $sb.ToString()
}
