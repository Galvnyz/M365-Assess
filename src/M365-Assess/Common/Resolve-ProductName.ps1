function Get-ProductNameMap {
    <#
    .SYNOPSIS
        Returns the display name of each license product, keyed by SkuPartNumber.
    .DESCRIPTION
        The license report of this run has current names. The list that ships with the
        module fills the rest. A product that neither knows is left out.
    .PARAMETER ProjectRoot
        Path to the module root (contains assets/).
    .PARAMETER AssessmentFolder
        Path to the assessment output folder.
    .PARAMETER SkuPartNumber
        The products that need a name.
    .EXAMPLE
        Get-ProductNameMap -ProjectRoot $root -AssessmentFolder $folder -SkuPartNumber 'SPE_E5'
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$ProjectRoot,

        [Parameter()]
        [string]$AssessmentFolder,

        [Parameter()]
        [AllowEmptyCollection()]
        [string[]]$SkuPartNumber = @()
    )

    $names = @{}
    $licenseCsv = if ($AssessmentFolder) { Join-Path -Path $AssessmentFolder -ChildPath '08-License-Summary.csv' }
    if ($licenseCsv -and (Test-Path -LiteralPath $licenseCsv)) {
        foreach ($row in Import-Csv -LiteralPath $licenseCsv) {
            if ($row.SkuPartNumber) { $names[$row.SkuPartNumber] = $row.License }
        }
    }
    $bundledCsv = Join-Path -Path $ProjectRoot -ChildPath 'assets/sku-friendly-names.csv'
    if (@($SkuPartNumber | Where-Object { $_ -and -not $names[$_] }).Count -and (Test-Path -Path $bundledCsv)) {
        foreach ($row in Import-Csv -Path $bundledCsv) {
            $sku = $row.String_Id.Trim()
            if (-not $names[$sku]) { $names[$sku] = $row.Product_Display_Name }
        }
    }
    $names
}
