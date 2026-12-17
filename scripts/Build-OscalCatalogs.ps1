<#
.SYNOPSIS
    Generates the OSCAL catalogs for NIST SP 800-171 Rev. 2 and CMMC Level 2 (#1190).
.DESCRIPTION
    NIST publishes no OSCAL catalog for SP 800-171 Rev. 2, the revision CMMC
    Level 2 is bound to, so the OSCAL export ships its own. Both catalogs are
    built from NIST's SP 800-171 Rev. 2 security requirements CSV (public
    domain; Family, Basic/Derived, Identifier, Sort-As, Security Requirement,
    Discussion), kept in the SecFrame reference library at
    NIST/sp800-171r2-security-reqs.csv.

    Control ids (OSCAL ids must start with a letter):
      NIST SP 800-171 Rev. 2   sp800-171r2-3.1.1
      CMMC Level 2             ac.l2-3.1.1  (the practice id, lower case)
    Every control has a statement part (<id>_smt), an assessment objective
    part (<id>_obj, the target of export findings) and, for 800-171, the NIST
    discussion as guidance (<id>_gdn).

    UUIDs are name-based, so re-running on the same CSV gives the same files
    apart from last-modified.
.PARAMETER CsvPath
    Path to sp800-171r2-security-reqs.csv.
.PARAMETER OutputFolder
    Defaults to src/M365-Assess/controls/oscal.
.EXAMPLE
    pwsh -NoProfile -File ./scripts/Build-OscalCatalogs.ps1 -CsvPath ../SecFrame/NIST/sp800-171r2-security-reqs.csv
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$CsvPath,

    [Parameter()]
    [string]$OutputFolder = (Join-Path -Path $PSScriptRoot -ChildPath '../src/M365-Assess/controls/oscal')
)

$ErrorActionPreference = 'Stop'
. (Join-Path -Path $PSScriptRoot -ChildPath '../src/M365-Assess/Common/Export-OscalAssessmentResults.ps1')

$familyAbbrev = [ordered]@{
    'Access Control'                         = 'AC'
    'Awareness and Training'                 = 'AT'
    'Audit and Accountability'               = 'AU'
    'Configuration Management'               = 'CM'
    'Identification and Authentication'      = 'IA'
    'Incident Response'                      = 'IR'
    'Maintenance'                            = 'MA'
    'Media Protection'                       = 'MP'
    'Personnel Security'                     = 'PS'
    'Physical Protection'                    = 'PE'
    'Risk Assessment'                        = 'RA'
    'Security Assessment'                    = 'CA'
    'System and Communications Protection'   = 'SC'
    'System and Information Integrity'       = 'SI'
}

$rows = @(Import-Csv -Path $CsvPath | ForEach-Object {
    # The CSV header has a leading space on ' Security Requirement'.
    $req = ($_.PSObject.Properties | Where-Object { $_.Name.Trim() -eq 'Security Requirement' }).Value
    [pscustomobject]@{
        Family      = $_.Family.Trim()
        Type        = $_.'Basic/Derived Security Requirement'.Trim()
        Identifier  = $_.Identifier.Trim()
        SortAs      = $_.'Sort-As'.Trim()
        Requirement = ([string]$req).Trim()
        Discussion  = ([string]$_.Discussion).Trim()
    }
})
if ($rows.Count -ne 110) { throw "Expected 110 SP 800-171 Rev. 2 requirements, found $($rows.Count) in '$CsvPath'." }
foreach ($fam in ($rows.Family | Select-Object -Unique)) {
    if (-not $familyAbbrev.Contains($fam)) { throw "Unknown family '$fam' in '$CsvPath'." }
}

$now = [datetimeoffset]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
$sourceHref = 'https://csrc.nist.gov/pubs/sp/800/171/r2/upd1/final'
$sourceUuid = New-OscalUuid -Name 'resource|nist-sp-800-171-r2'

function New-CatalogDocument {
    param([string]$Key, [string]$Title, [string]$Version, [string]$Remarks, [object[]]$Groups)
    [ordered]@{
        catalog = [ordered]@{
            uuid     = New-OscalUuid -Name "catalog|$Key"
            metadata = [ordered]@{
                title           = $Title
                'last-modified' = $now
                version         = $Version
                'oscal-version' = '1.1.3'
                props           = @([ordered]@{ name = 'generated-by'; ns = 'https://github.com/Galvnyz/M365-Assess/ns/oscal'; value = 'scripts/Build-OscalCatalogs.ps1' })
                links           = @([ordered]@{ href = "#$sourceUuid"; rel = 'source' })
                remarks         = $Remarks
            }
            groups   = @($Groups)
            'back-matter' = [ordered]@{
                resources = @([ordered]@{
                    uuid     = $sourceUuid
                    title    = 'NIST SP 800-171 Rev. 2: Protecting Controlled Unclassified Information in Nonfederal Systems and Organizations'
                    citation = [ordered]@{ text = 'NIST SP 800-171 Rev. 2 (February 2020, includes updates as of January 28, 2021)' }
                    rlinks   = @([ordered]@{ href = $sourceHref })
                })
            }
        }
    }
}

# -- NIST SP 800-171 Rev. 2 ------------------------------------------------
$nistGroups = foreach ($fam in $familyAbbrev.Keys) {
    $famRows = @($rows | Where-Object { $_.Family -eq $fam } | Sort-Object SortAs)
    if ($famRows.Count -eq 0) { continue }
    $famNum = $famRows[0].Identifier -replace '^(3\.\d+)\..*$', '$1'
    [ordered]@{
        id       = "sp800-171r2-$famNum"
        class    = 'family'
        title    = $fam
        controls = @(foreach ($r in $famRows) {
            $id = "sp800-171r2-$($r.Identifier)"
            $parts = @(
                [ordered]@{ id = "${id}_smt"; name = 'statement'; prose = $r.Requirement }
                [ordered]@{ id = "${id}_obj"; name = 'assessment-objective'; prose = "Determine if the requirement is met: $($r.Requirement)" }
            )
            if ($r.Discussion) { $parts += [ordered]@{ id = "${id}_gdn"; name = 'guidance'; prose = $r.Discussion } }
            [ordered]@{
                id    = $id
                class = 'requirement'
                title = "Requirement $($r.Identifier)"
                props = @(
                    [ordered]@{ name = 'label'; value = $r.Identifier }
                    [ordered]@{ name = 'sort-id'; value = $r.SortAs }
                    [ordered]@{ name = 'requirement-type'; ns = 'https://github.com/Galvnyz/M365-Assess/ns/oscal'; value = $r.Type.ToLowerInvariant() }
                )
                parts = $parts
            }
        })
    }
}
$nistParams = @{
    Key     = 'nist-sp-800-171-r2'
    Version = 'r2-upd1'
    Groups  = $nistGroups
    Title   = 'NIST SP 800-171 Rev. 2 (OSCAL rendering for M365-Assess)'
    Remarks = 'Unofficial OSCAL rendering of the NIST SP 800-171 Rev. 2 security requirements, generated from the NIST requirements CSV because NIST publishes an OSCAL catalog for Rev. 3 only. Requirement text is verbatim; ids are sp800-171r2-<identifier>.'
}
$nistDoc = New-CatalogDocument @nistParams

# -- CMMC Level 2 ----------------------------------------------------------
$cmmcGroups = foreach ($fam in $familyAbbrev.Keys) {
    $abbr = $familyAbbrev[$fam]
    $famRows = @($rows | Where-Object { $_.Family -eq $fam } | Sort-Object SortAs)
    if ($famRows.Count -eq 0) { continue }
    [ordered]@{
        id       = "cmmc-$($abbr.ToLowerInvariant())"
        class    = 'domain'
        title    = "$fam ($abbr)"
        controls = @(foreach ($r in $famRows) {
            $practice = "$abbr.L2-$($r.Identifier)"
            $id = $practice.ToLowerInvariant()
            [ordered]@{
                id    = $id
                class = 'practice'
                title = $practice
                props = @(
                    [ordered]@{ name = 'label'; value = $practice }
                    [ordered]@{ name = 'sort-id'; value = "$abbr-$($r.SortAs)" }
                    [ordered]@{ name = 'nist-sp-800-171-r2'; ns = 'https://github.com/Galvnyz/M365-Assess/ns/oscal'; value = $r.Identifier }
                )
                links = @([ordered]@{ href = "#$sourceUuid"; rel = 'reference'; text = "NIST SP 800-171 Rev. 2 requirement $($r.Identifier)" })
                parts = @(
                    [ordered]@{ id = "${id}_smt"; name = 'statement'; prose = $r.Requirement }
                    [ordered]@{ id = "${id}_obj"; name = 'assessment-objective'; prose = "Determine if the practice is met: $($r.Requirement)" }
                )
            }
        })
    }
}
$cmmcParams = @{
    Key     = 'cmmc-level-2'
    Version = '2.0'
    Groups  = $cmmcGroups
    Title   = 'CMMC Level 2 practices (OSCAL rendering for M365-Assess)'
    Remarks = 'Unofficial OSCAL rendering of the 110 CMMC Level 2 practices (32 CFR 170), one per NIST SP 800-171 Rev. 2 requirement, with the requirement text as the statement. Practice ids are the CMMC ids in lower case (AC.L2-3.1.1 is ac.l2-3.1.1). Assessment objectives are not broken out; see the CMMC Level 2 Assessment Guide.'
}
$cmmcDoc = New-CatalogDocument @cmmcParams

$null = New-Item -Path $OutputFolder -ItemType Directory -Force
$out = @(
    @{ Doc = $nistDoc; File = 'nist-800-171-r2_catalog.json' }
    @{ Doc = $cmmcDoc; File = 'cmmc-l2_catalog.json' }
)
foreach ($o in $out) {
    $path = Join-Path -Path $OutputFolder -ChildPath $o.File
    ConvertTo-Json -InputObject $o.Doc -Depth 30 | Set-Content -Path $path -Encoding UTF8
    Write-Output (Resolve-Path -Path $path).Path
}
