function Save-TenantLogo {
    <#
    .SYNOPSIS
        Saves the tenant's company branding logo next to the assessment results.
    .DESCRIPTION
        Reads the default sign-in branding from Microsoft Graph and writes the logo
        to _Tenant-Logo.png or _Tenant-Logo.jpg. White label reports show it in the
        header, and keeping the file lets a report be regenerated without a connection.

        The square logo is preferred because the header already spells out the company
        name; the banner logo is the fallback. A tenant without custom branding, or an
        app without permission to read it, is not an assessment problem: the function
        returns nothing and the report shows the name alone.
    .PARAMETER TenantId
        GUID of the connected tenant.
    .PARAMETER OutputFolder
        Assessment folder that receives the logo.
    .OUTPUTS
        Path of the saved logo, or nothing when there is no usable logo.
    .EXAMPLE
        Save-TenantLogo -TenantId $tenantIdentity.Guid -OutputFolder $assessmentFolder
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$TenantId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OutputFolder
    )

    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/TenantLogo.ps1')

    foreach ($property in 'squareLogo', 'bannerLogo') {
        $download = [IO.Path]::GetTempFileName()
        try {
            $request = @{
                Uri            = "/v1.0/organization/$TenantId/branding/localizations/default/$property"
                OutputFilePath = $download
                NotFoundOk     = $true
                WarningAction  = 'SilentlyContinue'
                ErrorAction    = 'Stop'
            }
            Invoke-SafeGraphRequest @request
            # Graph answers with an empty body when this logo is not set.
            $type = Get-TenantLogoType -Path $download
            if (-not $type) { continue }
            $extension = if ($type -eq 'image/png') { 'png' } else { 'jpg' }
            $target = Join-Path -Path $OutputFolder -ChildPath "_Tenant-Logo.$extension"
            Copy-Item -LiteralPath $download -Destination $target -Force -ErrorAction Stop
            return $target
        }
        catch {
            Write-Verbose "Company logo ($property) not available: $($_.Exception.Message)"
        }
        finally {
            Remove-Item -LiteralPath $download -Force -ErrorAction SilentlyContinue
        }
    }
}
