<#
.SYNOPSIS
    Reads the logos shown in white label reports.
.DESCRIPTION
    Save-TenantLogo writes the tenant's own logo during a run, and -LogoPath supplies
    another one. Export-AssessmentReport embeds either in white label reports. The file
    type is taken from its content, never its name.
#>

function Get-TenantLogoType {
    <#
    .SYNOPSIS
        Returns the media type of a PNG or JPEG logo, or nothing for any other file.
    .PARAMETER Path
        File to inspect.
    .PARAMETER MaximumBytes
        Larger files are rejected. Entra limits square logos to 10 KB and banner logos
        to 245 x 36 pixels, so 256 KB is ample for a tenant logo.
    .EXAMPLE
        Get-TenantLogoType -Path './_Tenant-Logo.png'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [long]$MaximumBytes = 256KB
    )

    $file = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $file -or $file.Length -lt 8 -or $file.Length -gt $MaximumBytes) { return }
    $signature = [Convert]::ToHexString([IO.File]::ReadAllBytes($file.FullName), 0, 8)
    if ($signature -eq '89504E470D0A1A0A') { return 'image/png' }
    if ($signature.StartsWith('FFD8FF')) { return 'image/jpeg' }
}

function Get-TenantLogoDataUri {
    <#
    .SYNOPSIS
        Returns the saved company logo as a data URI, or nothing when there is none.
    .PARAMETER AssessmentFolder
        Folder holding _Tenant-Logo.png or _Tenant-Logo.jpg.
    .EXAMPLE
        Get-TenantLogoDataUri -AssessmentFolder $AssessmentFolder
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$AssessmentFolder
    )

    foreach ($name in '_Tenant-Logo.png', '_Tenant-Logo.jpg') {
        $path = Join-Path -Path $AssessmentFolder -ChildPath $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $type = Get-TenantLogoType -Path $path
        if ($type) { return ConvertTo-LogoDataUri -Path $path }
    }
}

function Get-ReportLogoType {
    <#
    .SYNOPSIS
        Returns the media type of an SVG, PNG or JPEG file, or nothing for any other file.
    .DESCRIPTION
        SVG is accepted only for a logo the assessor supplies. The report shows it in an
        image element, where browsers run no scripts and load no outside content.
    .PARAMETER Path
        File to inspect.
    .EXAMPLE
        Get-ReportLogoType -Path './logo.svg'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $type = Get-TenantLogoType -Path $Path -MaximumBytes 1MB
    if ($type) { return $type }
    $text = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
    # The root element may follow an XML declaration, comments and a DOCTYPE. Browsers show
    # a standalone SVG only when it names the SVG namespace.
    $start = '(?s)^\s*(<\?.*?\?>\s*|<!--.*?-->\s*|<!DOCTYPE[^\[>]*(\[.*?\])?\s*>\s*)*<svg[\s>]'
    if ($text -match $start -and $text.Contains('http://www.w3.org/2000/svg')) { return 'image/svg+xml' }
}

function ConvertTo-LogoDataUri {
    <#
    .SYNOPSIS
        Returns a logo file as a data URI.
    .PARAMETER Path
        SVG, PNG or JPEG file.
    .EXAMPLE
        ConvertTo-LogoDataUri -Path './logo.svg'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    "data:$(Get-ReportLogoType -Path $Path);base64,$([Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)))"
}

function Resolve-ReportLogo {
    <#
    .SYNOPSIS
        Checks a -LogoPath value and returns the full path of the file.
    .PARAMETER Path
        The value passed to -LogoPath.
    .PARAMETER WhiteLabel
        Whether the report is white label. The regular header keeps its own brand.
    .PARAMETER ReportMode
        The previous (Legacy) renderer has no place for a logo.
    .EXAMPLE
        Resolve-ReportLogo -Path './logo.svg' -WhiteLabel
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$WhiteLabel,

        [string]$ReportMode = 'Full'
    )

    if (-not $WhiteLabel) { throw '-LogoPath needs -WhiteLabel. Reports without -WhiteLabel keep the M365 Assess header.' }
    if ($ReportMode -eq 'Legacy') { throw '-LogoPath requires Full or Lightweight report mode.' }
    $file = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($file -isnot [IO.FileInfo]) { throw "Logo file not found: $Path" }
    if ($file.Length -gt 1MB) { throw "The logo file is larger than 1 MB: $Path" }
    if (-not (Get-ReportLogoType -Path $file.FullName)) { throw "The logo must be an SVG, PNG or JPEG image: $Path" }
    return $file.FullName
}
