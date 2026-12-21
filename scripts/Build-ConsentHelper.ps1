<#
.SYNOPSIS
    Bundles the module's consent logic into the single file sent to customers.
#>
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot '../Setup/Add-M365AssessmentPermissions.txt')
)

$ErrorActionPreference = 'Stop'
$setup = Join-Path $PSScriptRoot '../src/M365-Assess/Setup'
$template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ConsentHelper.template.ps1.txt') -Raw
$definitions = Get-Content -LiteralPath (Join-Path $setup 'PermissionDefinitions.ps1') -Raw

# Take only the function, excluding the module's top-level dot-source. Replace
# its profile loader inside the original guard so a download never runs a
# neighboring .ps1 file or relies on an installed copy of M365-Assess.
$source = Join-Path $setup 'Grant-M365AssessConsent.ps1'
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$parseErrors)
if ($parseErrors) { throw ($parseErrors -join "`n") }
$grant = $ast.EndBlock.Statements | Where-Object Name -eq 'Grant-M365AssessConsent'
$profileGuard = @($grant.Body.EndBlock.Statements | Where-Object {
    $_ -is [System.Management.Automation.Language.IfStatementAst] -and $_.Extent.Text.Contains('Save-M365ConnectionProfile.ps1')
})
if ($profileGuard.Count -ne 1) { throw 'Review the standalone profile integration. The module profile loader changed.' }
$functionText = $grant.Extent.Text.Replace($profileGuard[0].Clauses[0].Item2.Extent.Text, @'
{
        Save-StandaloneProfile -TenantId $TenantId -ClientId $ClientId -Thumbprint $CertificateThumbprint -AppName $spDisplayName
    }
'@)

$helper = $template.Replace('# <consent-source>', "$($definitions.TrimEnd())`n`n$functionText").Replace("`r`n", "`n")
$outputAst = [System.Management.Automation.Language.Parser]::ParseInput($helper, [ref]$null, [ref]$parseErrors)
if ($parseErrors) { throw ($parseErrors -join "`n") }
if ($outputAst.Find({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq 'Dot' }, $true)) {
    throw 'The standalone consent helper cannot dot-source other scripts.'
}
Set-Content -LiteralPath $OutputPath -Value $helper -NoNewline -Encoding utf8
