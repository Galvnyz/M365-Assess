<#
.SYNOPSIS
    Measure a bounded fictional SharePoint membership import without connecting.
.PARAMETER Folder
    New directory for the generated source, inventory and normalized review.
.EXAMPLE
    ./tests/JavaScript/spo-scale.ps1 -Folder ./spo-import-scale
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Folder)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../../src/M365-Assess/Orchestrator/AssessmentHelpers.ps1"
. "$PSScriptRoot/../../src/M365-Assess/Orchestrator/Invoke-SharePointReview.ps1"
$dir = (New-Item -Path $Folder -ItemType Directory).FullName
$inputs=(New-Item -Path "$dir/exports" -ItemType Directory).FullName
$tenant='aaaaaaaa-1111-2222-3333-444444444444'
$site='dddddddd-1111-2222-3333-444444444441'
$parent='bbbbbbbb-1111-2222-3333-444444444441'
$stamp=[datetime]::UtcNow.AddHours(-1).ToString('o')
[pscustomobject]@{TenantId=$tenant;SiteId=$site;SiteCollectionId=$site;SiteName='Scale';SiteUrl='https://example.sharepoint.com/sites/scale';IdentityStatus='Verified'} | Export-Csv "$dir/31-SharePoint-Inventory.csv"
$summary=[Collections.Generic.List[pscustomobject]]::new()
$summary.Add([pscustomobject]@{FileName='31-SharePoint-Inventory.csv';Status='Complete'; Items=1})
$buffer=[Collections.Generic.List[string]]::new()
$buffer.Add("TenantId,SiteId,ObservedAtUtc,AccessRecord,GroupId,GroupKind,PrincipalType,PrincipalId,AccountState,Secret")
for($i=1;$i -le 25001;$i++){
    $id = 'cccccccc-1111-2222-3333-'+$i.ToString('D12')
    $buffer.Add("$tenant,$site,$stamp,Member,$parent,Group,User,$id,Enabled,private-canary")
}
[IO.File]::WriteAllLines("$inputs/roster.csv",$buffer)
$watch=[Diagnostics.Stopwatch]::StartNew()
Invoke-SharePointReview -TenantId $tenant -ReportPath $inputs -AssessmentFolder $dir -SummaryResults $summary -WarningAction SilentlyContinue
$watch.Stop()
$output=Get-Item "$dir/31b-SharePoint-Review.csv"
$peak=[math]::Round((Get-Process -Id $PID).PeakWorkingSet64/1MB,1)
$counts=Import-Csv $output | Group-Object Kind -NoElement
[pscustomobject]@{Rows=$summary[-1].Items;Status=$summary[-1].Status;Seconds=[math]::Round($watch.Elapsed.TotalSeconds,1);PeakWorkingSetMiB=$peak;InputBytes=(Get-Item "$inputs/roster.csv").Length;OutputBytes=$output.Length}
if (($counts | Where-Object Name -eq Member).Count -ne 25000 -or ($counts | Where-Object Name -eq Coverage).Count -ne 1 -or $summary[-1].Status -ne 'Partial' -or (Select-String -Path $output -Pattern 'private-canary|cccccccc-1111-2222-3333' -Quiet)){throw 'cap or field projection error'}
