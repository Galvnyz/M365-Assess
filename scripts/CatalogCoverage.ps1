<#
.SYNOPSIS
    Catalog-relative framework coverage helpers for scripts/Build-RegistryStats.ps1.
.DESCRIPTION
    Registry mappings are often finer-grained than a framework's catalog: SOC 2
    points of focus (CC6.1-POF3), CMMC assessment objectives (AC.L2-3.1.1[a]),
    PCI DSS sub-requirements (8.3.10), MITRE sub-techniques (T1059.001). Counting
    those raw IDs against the catalog's totalControls gives figures over 100%.

    Get-CatalogControlId normalizes one mapped ID to the catalog's granularity and
    says whether it falls inside the catalog. Get-CatalogCoverage applies it to a
    set of mapped IDs and returns covered / total / percent plus the IDs that fall
    outside the catalog. Where a framework file enumerates its catalog
    (scoring.criteria), that list is the denominator and anything that matches no
    entry is reported as outside it; otherwise totalControls is the denominator.

    Dot-source this file; it defines functions only.
.EXAMPLE
    PS> . ./scripts/CatalogCoverage.ps1
    PS> Get-CatalogControlId -FrameworkKey 'soc2' -ControlId 'CC6.1-POF3'
    Returns @{ Id = 'CC6.1'; Outside = $false; Reason = $null } when the SOC 2 file
    enumerates CC6.1.
#>

# CMMC Level 1 practices are written as FAR 52.204-21 clauses (AC.L1-B.1.I); the
# catalog (110 Level 2 practices) carries each one as its NIST 800-171 equivalent.
$script:CmmcL1ToL2 = @{
    'B.1.I'    = '3.1.1'
    'B.1.II'   = '3.1.2'
    'B.1.III'  = '3.1.20'
    'B.1.IV'   = '3.1.22'
    'B.1.V'    = '3.5.1'
    'B.1.VI'   = '3.5.2'
    'B.1.VII'  = '3.8.3'
    'B.1.VIII' = '3.10.1'
    'B.1.IX'   = '3.10.3'
    'B.1.X'    = '3.13.1'
    'B.1.XI'   = '3.13.5'
    'B.1.XII'  = '3.14.1'
    'B.1.XIII' = '3.14.2'
    'B.1.XIV'  = '3.14.4'
    'B.1.XV'   = '3.14.5'
}

function Get-CatalogControlId {
    <#
    .SYNOPSIS
        Normalizes a mapped control ID to the framework catalog's granularity.
    .DESCRIPTION
        Returns a hashtable with Id (the catalog-level ID, or $null), Outside ($true
        when the ID is not part of the catalog the denominator counts) and Reason.
    .PARAMETER FrameworkKey
        Registry framework key, for example 'soc2' or 'cmmc'.
    .PARAMETER ControlId
        One mapped control ID as written in registry.json.
    .PARAMETER Catalog
        Enumerated catalog IDs for frameworks whose file lists them (scoring.criteria).
    .PARAMETER Groups
        The framework's group keys, used to flag SCuBA policies whose product is not
        in the catalog.
    .EXAMPLE
        Get-CatalogControlId -FrameworkKey 'mitre-attack' -ControlId 'T1059.001'
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$FrameworkKey,

        [Parameter(Mandatory)]
        [string]$ControlId,

        [Parameter()]
        [string[]]$Catalog = @(),

        [Parameter()]
        [string[]]$Groups = @()
    )

    $raw = $ControlId.Trim()

    # Enumerated catalogs: longest catalog entry that is a prefix of the ID at a
    # segment boundary (CC6.1-POF3 -> CC6.1, 164.308(a)(1)(ii)(D) -> 164.308).
    if ($Catalog.Count -gt 0) {
        $match = $Catalog |
            Where-Object { $raw -eq $_ -or $raw -match ('^' + [regex]::Escape($_) + '[.\-(]') } |
            Sort-Object -Property Length -Descending |
            Select-Object -First 1
        if ($match) { return @{ Id = $match; Outside = $false; Reason = $null } }
        return @{ Id = $null; Outside = $true; Reason = 'not in the enumerated catalog' }
    }

    switch ($FrameworkKey) {
        'cisa-scuba' {
            if ($raw -match '^(MS\.[A-Z]+)\.') {
                $product = $Matches[1]
                if ($Groups.Count -gt 0 -and $Groups -notcontains $product) {
                    return @{ Id = $null; Outside = $true; Reason = "product $product is not in the catalog" }
                }
            }
            return @{ Id = $raw; Outside = $false; Reason = $null }
        }
        'cmmc' {
            $id = $raw -replace '\[[^\]]*\]$', ''
            if ($id -match '^[A-Z]{2}\.L2-(3\.\d+\.\d+)$') { return @{ Id = $Matches[1]; Outside = $false; Reason = $null } }
            if ($id -match '^[A-Z]{2}\.L1-(B\.1\.[IVX]+)') {
                $l2 = $script:CmmcL1ToL2[$Matches[1].ToUpperInvariant()]
                if ($l2) { return @{ Id = $l2; Outside = $false; Reason = $null } }
            }
            if ($id -match '\.L3-') { return @{ Id = $null; Outside = $true; Reason = 'Level 3 practice (catalog counts Level 2)' } }
            return @{ Id = $null; Outside = $true; Reason = 'unrecognized practice ID' }
        }
        'cis-controls-v8' {
            if ($raw -match '^\d+\.0$') { return @{ Id = $null; Outside = $true; Reason = 'control-level ID (catalog counts safeguards)' } }
            return @{ Id = $raw; Outside = $false; Reason = $null }
        }
        { $_ -in 'gdpr' } {
            if ($raw -match '^(Article \d+)') { return @{ Id = $Matches[1]; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'unrecognized article' }
        }
        'nis2' {
            # Paragraph and point level (Article 21.2(b)); sub-points fold into the point.
            if ($raw -match '^(Article \d+\.\d+(\([a-z]\))?)') { return @{ Id = $Matches[1]; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'unrecognized article' }
        }
        { $_ -in 'iso-27001', 'iso-27002' } {
            $id = $raw -replace '\([a-z]\)$', ''
            if ($id -match '^[5-8]\.\d+$') { return @{ Id = $id; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'management clause (catalog counts Annex A controls)' }
        }
        'mitre-attack' {
            if ($raw -match '^(T\d{4})') { return @{ Id = $Matches[1]; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'unrecognized technique' }
        }
        'nist-800-171' {
            if ($raw -match '^3\.\d+\.\d+$') { return @{ Id = $raw; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'non-federal organization (NFO) control (catalog counts the 110 requirements)' }
        }
        'nist-csf' {
            if ($raw -match '^[A-Z]{2}\.[A-Z]{2}-\d+$') { return @{ Id = $raw; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'function or category ID (catalog counts subcategories)' }
        }
        'pci-dss' {
            if ($raw -match '^(A?\d+\.\d+)') { return @{ Id = $Matches[1]; Outside = $false; Reason = $null } }
            return @{ Id = $null; Outside = $true; Reason = 'top-level requirement (catalog counts x.y requirements)' }
        }
        default {
            return @{ Id = $raw; Outside = $false; Reason = $null }
        }
    }
}

function Get-CatalogCoverage {
    <#
    .SYNOPSIS
        Computes catalog-relative coverage for one framework.
    .PARAMETER FrameworkKey
        Registry framework key.
    .PARAMETER ControlIds
        Distinct mapped control IDs (from emitted checks only).
    .PARAMETER Definition
        The framework definition object from controls/frameworks/*.json.
    .EXAMPLE
        Get-CatalogCoverage -FrameworkKey 'soc2' -ControlIds $ids -Definition $def
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$FrameworkKey,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$ControlIds,

        [Parameter(Mandatory)]
        [object]$Definition
    )

    # Enumerated catalogs: scoring.criteria keys (SOC 2, HIPAA) or the per-product
    # policy lists that CheckID 3.5.0 adds for CISA SCuBA.
    $catalog = @()
    if ($Definition.scoring -and $Definition.scoring.criteria) {
        $catalog = @($Definition.scoring.criteria.PSObject.Properties.Name)
    } elseif ($Definition.scoring -and $Definition.scoring.products) {
        $catalog = @($Definition.scoring.products.PSObject.Properties.Value | Where-Object { $_.policies } | ForEach-Object { $_.policies })
    }
    $groups = @()
    if ($Definition.groups) { $groups = @($Definition.groups.PSObject.Properties.Name) }

    $total = if ($catalog.Count -gt 0) { $catalog.Count } else { [int]$Definition.totalControls }
    $covered = [System.Collections.Generic.HashSet[string]]::new()
    $outside = [System.Collections.Generic.List[string]]::new()
    foreach ($cid in $ControlIds) {
        $result = Get-CatalogControlId -FrameworkKey $FrameworkKey -ControlId $cid -Catalog $catalog -Groups $groups
        if ($result.Outside) { $outside.Add($cid) } else { [void]$covered.Add($result.Id) }
    }

    $percent = if ($total -gt 0) { [math]::Round(100 * $covered.Count / $total, 1) } else { $null }
    [pscustomobject]@{
        FrameworkKey = $FrameworkKey
        Covered      = $covered.Count
        Total        = $total
        Percent      = $percent
        Enumerated   = ($catalog.Count -gt 0)
        Unmapped     = @($catalog | Where-Object { -not $covered.Contains($_) })
        Outside      = @($outside | Sort-Object)
    }
}
