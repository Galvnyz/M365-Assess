function Get-FindingFile {
    <#
    .SYNOPSIS
        Returns the CSV files in an assessment folder that hold check results.
    .DESCRIPTION
        Collectors name their files freely, so a file is recognized by its CheckId
        and Status columns and not by its name (#1430). Files that start with '_'
        are written by the run itself and are left out.
    .PARAMETER AssessmentFolder
        The run's output folder.
    .EXAMPLE
        Get-FindingFile -AssessmentFolder $folder | ForEach-Object { Import-Csv -LiteralPath $_.FullName }
    #>
    [CmdletBinding()]
    [OutputType([System.IO.FileInfo])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$AssessmentFolder
    )

    Get-ChildItem -LiteralPath $AssessmentFolder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -eq '.csv' -and -not $_.Name.StartsWith('_') } |
        Sort-Object -Property Name |
        Where-Object {
            $columns = @("$(Get-Content -LiteralPath $_.FullName -TotalCount 1)" -split ',' | ForEach-Object { $_.Trim().Trim('"') })
            $columns -contains 'CheckId' -and $columns -contains 'Status'
        }
}
