<#
.SYNOPSIS
    Reads the tenant company logo saved with an assessment.
.DESCRIPTION
    Save-TenantLogo writes the file during a run; Export-AssessmentReport embeds it in
    white label reports. The file type is taken from its content, never its name.
#>

function Get-TenantLogoType {
    <#
    .SYNOPSIS
        Returns the media type of a PNG or JPEG logo, or nothing for any other file.
    .PARAMETER Path
        File to inspect. Empty files and files over 256 KB are rejected; Entra limits
        square logos to 10 KB and banner logos to 245 x 36 pixels.
    .EXAMPLE
        Get-TenantLogoType -Path './_Tenant-Logo.png'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $file = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $file -or $file.Length -lt 8 -or $file.Length -gt 256KB) { return }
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
        if ($type) { return "data:$type;base64,$([Convert]::ToBase64String([IO.File]::ReadAllBytes($path)))" }
    }
}
