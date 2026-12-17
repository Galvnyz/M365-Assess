BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:scriptPath = Join-Path $script:repoRoot 'scripts/Build-WikiPages.ps1'
    $script:outDir = Join-Path $TestDrive 'wiki'
    & $script:scriptPath -OutputPath $script:outDir -Repository 'Galvnyz/M365-Assess' | Out-Null
    $script:pages = Get-ChildItem -Path $script:outDir -Filter '*.md' -File
    $script:pageNames = $script:pages | ForEach-Object { $_.BaseName }
}

Describe 'Build-WikiPages' {
    It 'should generate Home, sidebar and footer' {
        $script:pageNames | Should -Contain 'Home'
        $script:pageNames | Should -Contain '_Sidebar'
        $script:pageNames | Should -Contain '_Footer'
    }

    It 'should publish every user and reference doc' {
        $sources = @(Get-ChildItem -Path (Join-Path $script:repoRoot 'docs/user') -Filter '*.md') +
            @(Get-ChildItem -Path (Join-Path $script:repoRoot 'docs/reference') -Filter '*.md')
        $published = Get-ChildItem -Path $script:outDir -Filter '*.md' | ForEach-Object {
            if ((Get-Content -Path $_.FullName -Raw) -match 'Source: \[`(?<src>[^`]+)`\]') { $Matches['src'] }
        }
        foreach ($source in $sources) {
            $relative = 'docs/' + $source.Directory.Name + '/' + $source.Name
            $published | Should -Contain $relative -Because "$relative should be listed in Build-WikiPages.ps1 so it reaches the wiki"
        }
    }

    It 'should leave no relative links to repository files' {
        $offenders = foreach ($page in $script:pages) {
            $inFence = $false
            foreach ($line in (Get-Content -Path $page.FullName)) {
                if ($line -match '^\s*(```|~~~)') { $inFence = -not $inFence; continue }
                if ($inFence) { continue }
                foreach ($m in [regex]::Matches($line, '\]\((?<t>[^)\s]+)')) {
                    $target = $m.Groups['t'].Value
                    if ($target -match '^(#|[a-zA-Z][a-zA-Z0-9+.-]*:)') { continue }
                    $pageName = ($target -split '#')[0]
                    if ($script:pageNames -notcontains $pageName) { "$($page.Name): $target" }
                }
            }
        }
        $offenders | Should -BeNullOrEmpty
    }

    It 'should produce identical output on consecutive runs' {
        $second = Join-Path $TestDrive 'wiki2'
        & $script:scriptPath -OutputPath $second -Repository 'Galvnyz/M365-Assess' | Out-Null
        foreach ($page in $script:pages) {
            (Get-Content -Path (Join-Path $second $page.Name) -Raw) | Should -Be (Get-Content -Path $page.FullName -Raw)
        }
    }
}
