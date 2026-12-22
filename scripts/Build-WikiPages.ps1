<#
.SYNOPSIS
    Builds the GitHub wiki pages from the user-facing docs in docs/user and docs/reference.
.DESCRIPTION
    The repository stays the source of truth for user documentation: pages are reviewed
    in pull requests, and the generated pages (Coverage, Permissions, Compliance) keep
    their CI drift checks. This script renders those docs as GitHub wiki pages so the
    wiki can serve as the reader-facing site.

    For every page listed in $script:WikiPages it:
      - copies the source markdown to <PageName>.md in the output folder
      - rewrites relative links between published docs to wiki page links (anchors kept)
      - rewrites other relative links to absolute GitHub URLs (blob, tree, or raw for images)
      - appends a footer naming the source file, so readers know where to propose edits

    It also writes Home.md, _Sidebar.md and _Footer.md.

    The wiki-sync workflow runs this on every push to main and pushes the result to the
    wiki repository. Wiki edits made in the browser are overwritten on the next sync.
.PARAMETER RepoRoot
    Repository root. Defaults to the parent of the script's directory.
.PARAMETER OutputPath
    Folder to write the wiki pages into (typically a clone of <repo>.wiki.git).
    Existing generated pages are overwritten; pages no longer listed are removed
    when they carry the generated-page marker.
.PARAMETER Repository
    owner/name used to build absolute GitHub links. Defaults to $env:GITHUB_REPOSITORY,
    then Galvnyz/M365-Assess.
.PARAMETER Branch
    Branch used in absolute links to repository files. Defaults to main.
.EXAMPLE
    PS> ./scripts/Build-WikiPages.ps1 -OutputPath ../M365-Assess.wiki
    Regenerates the wiki pages into a local clone of the wiki repository.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSCommandPath)),

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$OutputPath,

    [Parameter()]
    [string]$Repository = $(if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY } else { 'Galvnyz/M365-Assess' }),

    [Parameter()]
    [string]$Branch = 'main'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Ordered page list: source file (repo-relative) -> wiki page name, grouped for the sidebar.
# Page names become URLs (https://github.com/<repo>/wiki/<Page>), so keep them stable.
$script:WikiPages = @(
    @{ Group = 'Get started';       Source = 'docs/user/SCOPE.md';                 Page = 'Scope';                Title = 'What it covers' }
    @{ Group = 'Get started';       Source = 'docs/user/QUICKSTART.md';            Page = 'Quickstart';           Title = 'Quickstart' }
    @{ Group = 'Get started';       Source = 'docs/user/GCC-HIGH-SETUP.md';        Page = 'GCC-High-Setup';       Title = 'GCC High setup' }
    @{ Group = 'Run an assessment'; Source = 'docs/user/RUN.md';                   Page = 'Running-an-Assessment'; Title = 'Running an assessment' }
    @{ Group = 'Run an assessment'; Source = 'docs/user/AUTHENTICATION.md';        Page = 'Authentication';       Title = 'Authentication' }
    @{ Group = 'Run an assessment'; Source = 'docs/user/CICD.md';                  Page = 'CI-CD';                Title = 'CI/CD and continuous compliance' }
    @{ Group = 'Run an assessment'; Source = 'docs/reference/PERMISSIONS.md';      Page = 'Permissions';          Title = 'Permissions' }
    @{ Group = 'Run an assessment'; Source = 'docs/user/COMPROMISE-HUNT.md';       Page = 'Compromise-Hunt';      Title = 'Compromise hunt' }
    @{ Group = 'Review results';    Source = 'docs/user/REPORT-USER-GUIDE.md';     Page = 'Report-Guide';         Title = 'Using the HTML report' }
    @{ Group = 'Review results';    Source = 'docs/user/SHAREPOINT-REVIEW.md';    Page = 'SharePoint-Review';   Title = 'SharePoint access review' }
    @{ Group = 'Review results';    Source = 'docs/user/REPORT-MIGRATION.md';      Page = 'Report-Preview';       Title = 'Full and Lightweight reports' }
    @{ Group = 'Review results';    Source = 'docs/user/UNDERSTANDING-RESULTS.md'; Page = 'Understanding-Results'; Title = 'Understanding results' }
    @{ Group = 'Review results';    Source = 'docs/user/SCORING.md';               Page = 'Scoring';              Title = 'Scoring' }
    @{ Group = 'Review results';    Source = 'docs/user/COMPLIANCE.md';            Page = 'Compliance-Frameworks'; Title = 'Compliance frameworks' }
    @{ Group = 'Follow up';         Source = 'docs/user/FIRST-REMEDIATION.md';     Page = 'First-Remediation';    Title = 'Your first remediation' }
    @{ Group = 'Follow up';         Source = 'docs/user/ASSESSOR-DECISIONS.md';    Page = 'Assessor-Decisions';   Title = 'Assessor decisions' }
    @{ Group = 'Follow up';         Source = 'docs/user/REDACTED-REPORT.md';       Page = 'Redacted-Report';      Title = 'Share a redacted report' }
    @{ Group = 'Follow up';         Source = 'docs/user/EVIDENCE-PACKAGE.md';      Page = 'Evidence-Package';     Title = 'Evidence package' }
    @{ Group = 'Follow up';         Source = 'docs/user/OSCAL-EXPORT.md';          Page = 'OSCAL-Export';         Title = 'OSCAL export' }
    @{ Group = 'Reference';         Source = 'docs/reference/CHECK-STATUS-MODEL.md'; Page = 'Check-Status-Model'; Title = 'Check status model' }
    @{ Group = 'Reference';         Source = 'docs/reference/COVERAGE.md';         Page = 'Coverage';             Title = 'Coverage statistics' }
    @{ Group = 'Reference';         Source = 'docs/reference/LEVELS.md';           Page = 'Framework-Levels';     Title = 'Framework levels' }
    @{ Group = 'Reference';         Source = 'docs/reference/COMPATIBILITY.md';    Page = 'Module-Compatibility'; Title = 'Module compatibility' }
    @{ Group = 'Reference';         Source = 'docs/reference/SOVEREIGN-CLOUDS.md'; Page = 'Sovereign-Clouds';     Title = 'Sovereign clouds' }
    @{ Group = 'Reference';         Source = 'docs/reference/DATA-HANDLING.md';    Page = 'Data-Handling';        Title = 'Data handling' }
    @{ Group = 'Get help';          Source = 'docs/user/TROUBLESHOOTING.md';       Page = 'Troubleshooting';      Title = 'Troubleshooting' }
    @{ Group = 'Get help';          Source = 'docs/user/GLOSSARY.md';              Page = 'Glossary';             Title = 'Glossary' }
)

$script:GeneratedMarker = '<!-- generated by scripts/Build-WikiPages.ps1 -->'
$script:ImageExtensions = @('.png', '.jpg', '.jpeg', '.gif', '.svg', '.webp')

function Resolve-RepoRelativePath {
    <#
    .SYNOPSIS
        Resolves a link target relative to a source file into a repo-relative path.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$SourceFile,
        [Parameter(Mandatory)] [string]$Target
    )

    $parts = [System.Collections.Generic.List[string]]::new()
    $sourceDir = Split-Path -Path $SourceFile -Parent
    if ($sourceDir) {
        foreach ($segment in ($sourceDir -split '[\\/]')) { if ($segment) { $parts.Add($segment) } }
    }
    foreach ($segment in ($Target -split '/')) {
        if ($segment -eq '' -or $segment -eq '.') { continue }
        if ($segment -eq '..') {
            if ($parts.Count -gt 0) { $parts.RemoveAt($parts.Count - 1) }
            continue
        }
        $parts.Add($segment)
    }
    return ($parts -join '/')
}

function Convert-WikiLinkTarget {
    <#
    .SYNOPSIS
        Maps one markdown/HTML link target to its wiki equivalent.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$SourceFile,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Target,
        [Parameter(Mandatory)] [hashtable]$PageMap,
        [Parameter(Mandatory)] [string]$RepoUrl,
        [Parameter(Mandatory)] [string]$RawUrl,
        [Parameter(Mandatory)] [string]$RepoRoot,
        [switch]$IsImage
    )

    # Leave absolute URLs, in-page anchors, mail links and empty targets alone.
    if ($Target -eq '' -or $Target -match '^(#|[a-zA-Z][a-zA-Z0-9+.-]*:)') { return $Target }

    $path = $Target
    $anchor = ''
    $hashIndex = $Target.IndexOf('#')
    if ($hashIndex -ge 0) {
        $path = $Target.Substring(0, $hashIndex)
        $anchor = $Target.Substring($hashIndex)
    }

    $repoPath = Resolve-RepoRelativePath -SourceFile $SourceFile -Target $path

    if ($PageMap.ContainsKey($repoPath)) { return $PageMap[$repoPath] + $anchor }
    if ($repoPath -eq 'docs/INDEX.md') { return 'Home' + $anchor }
    if ($repoPath -eq '') { return "$RepoUrl$anchor" }

    $extension = [System.IO.Path]::GetExtension($repoPath).ToLowerInvariant()
    if ($IsImage -or $script:ImageExtensions -contains $extension) { return "$RawUrl/$repoPath" }

    $isDirectory = $path.EndsWith('/') -or (Test-Path -LiteralPath (Join-Path -Path $RepoRoot -ChildPath $repoPath) -PathType Container)
    $kind = if ($isDirectory) { 'tree' } else { 'blob' }
    return "$RepoUrl/$kind/$($script:LinkBranch)/$repoPath$anchor"
}

function Convert-WikiMarkdown {
    <#
    .SYNOPSIS
        Rewrites the links in one markdown document for the wiki. Fenced code blocks are left untouched.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [string]$Content,
        [Parameter(Mandatory)] [string]$SourceFile,
        [Parameter(Mandatory)] [hashtable]$PageMap,
        [Parameter(Mandatory)] [string]$RepoUrl,
        [Parameter(Mandatory)] [string]$RawUrl,
        [Parameter(Mandatory)] [string]$RepoRoot
    )

    $linkArgs = @{ SourceFile = $SourceFile; PageMap = $PageMap; RepoUrl = $RepoUrl; RawUrl = $RawUrl; RepoRoot = $RepoRoot }

    $markdownLink = [regex]'(?<bang>!?)\[(?<text>(?:[^\[\]]|\[[^\[\]]*\])*)\]\((?<target><[^>]*>|[^)\s]*)(?<title>\s+"[^"]*")?\)'
    $htmlAttribute = [regex]'(?<attr>\b(?:href|src|srcset))="(?<target>[^"]*)"'
    $referenceDef = [regex]'^(?<lead>\s{0,3}\[[^\]]+\]:\s*)(?<target>\S+)(?<rest>.*)$'

    $lines = $Content.Replace("`r`n", "`n") -split "`n"
    $inFence = $false
    $fenceMarker = ''
    $out = [System.Collections.Generic.List[string]]::new()

    foreach ($line in $lines) {
        if ($line -match '^\s*(?<fence>```+|~~~+)') {
            $marker = $Matches['fence'].Substring(0, 3)
            if (-not $inFence) { $inFence = $true; $fenceMarker = $marker }
            elseif ($marker -eq $fenceMarker) { $inFence = $false }
            $out.Add($line)
            continue
        }
        if ($inFence) { $out.Add($line); continue }

        $converted = $markdownLink.Replace($line, {
                param($m)
                $target = $m.Groups['target'].Value
                $wrapped = $target.StartsWith('<') -and $target.EndsWith('>')
                if ($wrapped) { $target = $target.Substring(1, $target.Length - 2) }
                $new = Convert-WikiLinkTarget @linkArgs -Target $target -IsImage:($m.Groups['bang'].Value -eq '!')
                if ($wrapped) { $new = "<$new>" }
                return "$($m.Groups['bang'].Value)[$($m.Groups['text'].Value)]($new$($m.Groups['title'].Value))"
            })

        $converted = $htmlAttribute.Replace($converted, {
                param($m)
                $isImage = $m.Groups['attr'].Value -ne 'href'
                $new = Convert-WikiLinkTarget @linkArgs -Target $m.Groups['target'].Value -IsImage:$isImage
                return "$($m.Groups['attr'].Value)=""$new"""
            })

        $converted = $referenceDef.Replace($converted, {
                param($m)
                $new = Convert-WikiLinkTarget @linkArgs -Target $m.Groups['target'].Value
                return "$($m.Groups['lead'].Value)$new$($m.Groups['rest'].Value)"
            })

        $out.Add($converted)
    }

    return ($out -join "`n")
}

# ------------------------------------------------------------------
# Build
# ------------------------------------------------------------------
$script:LinkBranch = $Branch
$repoUrl = "https://github.com/$Repository"
$rawUrl = "https://raw.githubusercontent.com/$Repository/$Branch"

$pageMap = @{}
foreach ($entry in $script:WikiPages) { $pageMap[$entry.Source] = $entry.Page }

if (-not (Test-Path -LiteralPath $OutputPath)) {
    $null = New-Item -Path $OutputPath -ItemType Directory -Force
}

$written = [System.Collections.Generic.List[string]]::new()

foreach ($entry in $script:WikiPages) {
    $sourcePath = Join-Path -Path $RepoRoot -ChildPath $entry.Source
    if (-not (Test-Path -LiteralPath $sourcePath)) {
        throw "Wiki source not found: $($entry.Source). Update `$script:WikiPages in scripts/Build-WikiPages.ps1."
    }

    $content = Get-Content -LiteralPath $sourcePath -Raw
    $body = Convert-WikiMarkdown -Content $content -SourceFile $entry.Source -PageMap $pageMap -RepoUrl $repoUrl -RawUrl $rawUrl -RepoRoot $RepoRoot

    $page = @(
        $script:GeneratedMarker
        $body.TrimEnd()
        ''
        '---'
        ''
        "<sub>Source: [``$($entry.Source)``]($repoUrl/blob/$Branch/$($entry.Source)). To suggest a change, edit that file in a pull request; wiki edits are overwritten on the next sync.</sub>"
        ''
    ) -join "`n"

    $pageFile = "$($entry.Page).md"
    Set-Content -LiteralPath (Join-Path -Path $OutputPath -ChildPath $pageFile) -Value $page -NoNewline -Encoding utf8
    $written.Add($pageFile)
}

# Home page
$groups = [ordered]@{}
foreach ($entry in $script:WikiPages) {
    if (-not $groups.Contains($entry.Group)) { $groups[$entry.Group] = [System.Collections.Generic.List[hashtable]]::new() }
    $groups[$entry.Group].Add($entry)
}

$homePage = [System.Text.StringBuilder]::new()
[void]$homePage.AppendLine($script:GeneratedMarker)
[void]$homePage.AppendLine('# M365 Assess documentation')
[void]$homePage.AppendLine()
[void]$homePage.AppendLine('**M365 Assess** checks a Microsoft 365 tenant from PowerShell without changing its settings, and produces an offline HTML report, CSV evidence and an Excel compliance matrix.')
[void]$homePage.AppendLine()
[void]$homePage.AppendLine('```powershell')
[void]$homePage.AppendLine('Install-Module M365-Assess -Scope CurrentUser')
[void]$homePage.AppendLine('Invoke-M365Assessment')
[void]$homePage.AppendLine('```')
[void]$homePage.AppendLine()
[void]$homePage.AppendLine("New here? Start with [What it covers](Scope) and the [Quickstart](Quickstart). Download the [sample report]($repoUrl/blob/$Branch/docs/sample-report/_Example-Report.html) to see the output.")
foreach ($group in $groups.Keys) {
    [void]$homePage.AppendLine()
    [void]$homePage.AppendLine("## $group")
    [void]$homePage.AppendLine()
    foreach ($entry in $groups[$group]) {
        [void]$homePage.AppendLine("- [$($entry.Title)]($($entry.Page))")
    }
}
[void]$homePage.AppendLine()
[void]$homePage.AppendLine('## Contributing')
[void]$homePage.AppendLine()
[void]$homePage.AppendLine("Contributor and maintainer docs (report internals, testing, release process, architecture decisions) stay in the repository under [``docs/``]($repoUrl/blob/$Branch/docs/INDEX.md). See the [contribution guide]($repoUrl/blob/$Branch/CONTRIBUTING.md).")
Set-Content -LiteralPath (Join-Path -Path $OutputPath -ChildPath 'Home.md') -Value $homePage.ToString() -NoNewline -Encoding utf8
$written.Add('Home.md')

# Sidebar
$sidebar = [System.Text.StringBuilder]::new()
[void]$sidebar.AppendLine($script:GeneratedMarker)
[void]$sidebar.AppendLine('**[Home](Home)**')
foreach ($group in $groups.Keys) {
    [void]$sidebar.AppendLine()
    [void]$sidebar.AppendLine("**$group**")
    foreach ($entry in $groups[$group]) {
        [void]$sidebar.AppendLine("- [$($entry.Title)]($($entry.Page))")
    }
}
[void]$sidebar.AppendLine()
[void]$sidebar.AppendLine("**Project**")
[void]$sidebar.AppendLine("- [Repository]($repoUrl)")
[void]$sidebar.AppendLine("- [Changelog]($repoUrl/blob/$Branch/CHANGELOG.md)")
[void]$sidebar.AppendLine("- [Report an issue]($repoUrl/issues)")
Set-Content -LiteralPath (Join-Path -Path $OutputPath -ChildPath '_Sidebar.md') -Value $sidebar.ToString() -NoNewline -Encoding utf8
$written.Add('_Sidebar.md')

$footer = @(
    $script:GeneratedMarker
    "<sub>This wiki is published from [``docs/``]($repoUrl/tree/$Branch/docs) on every merge to $Branch. Suggest changes with a pull request. [Report an issue]($repoUrl/issues) · [Security policy]($repoUrl/blob/$Branch/SECURITY.md)</sub>"
    ''
) -join "`n"
Set-Content -LiteralPath (Join-Path -Path $OutputPath -ChildPath '_Footer.md') -Value $footer -NoNewline -Encoding utf8
$written.Add('_Footer.md')

# Remove generated pages that are no longer listed (hand-written pages are kept).
foreach ($existing in Get-ChildItem -LiteralPath $OutputPath -Filter '*.md' -File) {
    if ($written -contains $existing.Name) { continue }
    $firstLine = Get-Content -LiteralPath $existing.FullName -TotalCount 1
    if ($firstLine -eq $script:GeneratedMarker) {
        Remove-Item -LiteralPath $existing.FullName
        Write-Verbose "removed stale page: $($existing.Name)"
    }
}

Write-Host "Wrote $($written.Count) wiki pages to $OutputPath"
