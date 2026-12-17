<#
.SYNOPSIS
    #960: a published output schema cannot change without a schemaVersion bump.
.DESCRIPTION
    src/M365-Assess/schemas/schema-versions.json records a content hash for every
    schema at every schemaVersion. Editing a schema while keeping its
    schemaVersion const changes the hash and fails here. To change a schema:
    bump its schemaVersion const (and the producer that writes it), then add the
    new version and the hash printed by the failure to schema-versions.json.
    Never edit the hash of a version that has shipped.
#>

BeforeDiscovery {
    $schemaDir = Join-Path -Path $PSScriptRoot -ChildPath '../../src/M365-Assess/schemas'
    $script:schemaCases = @(Get-ChildItem -Path $schemaDir -Filter '*.schema.json' | ForEach-Object {
        @{ Name = ($_.Name -replace '\.schema\.json$', ''); Path = $_.FullName }
    })
}

BeforeAll {
    $script:src = Join-Path -Path $PSScriptRoot -ChildPath '../../src/M365-Assess'
    $script:lock = Get-Content -Path (Join-Path -Path $script:src -ChildPath 'schemas/schema-versions.json') -Raw | ConvertFrom-Json -AsHashtable

    function Get-SchemaContentHash {
        param([string]$Path)
        $text = [System.IO.File]::ReadAllText($Path).TrimStart([char]0xFEFF) -replace "`r`n", "`n"
        $text = ($text -split "`n" | ForEach-Object { $_.TrimEnd() }) -join "`n"
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($text.TrimEnd())
        return [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    }
}

Describe 'Published schema versioning (#960)' {
    It '<Name> declares a const schemaVersion' -ForEach $script:schemaCases {
        $schema = Get-Content -Path $Path -Raw | ConvertFrom-Json
        $schema.properties.schemaVersion.const | Should -Match '^\d+\.\d+$'
        @($schema.required) | Should -Contain 'schemaVersion'
    }

    It '<Name> is unchanged for its schemaVersion, or the version was bumped' -ForEach $script:schemaCases {
        $version = (Get-Content -Path $Path -Raw | ConvertFrom-Json).properties.schemaVersion.const
        $hash = Get-SchemaContentHash -Path $Path
        $script:lock.schemas.ContainsKey($Name) | Should -BeTrue -Because "add '$Name' to schemas/schema-versions.json"
        $versions = $script:lock.schemas[$Name]
        $versions.ContainsKey($version) | Should -BeTrue -Because "schemaVersion $version of $Name is new: add `"$version`": `"$hash`" to schemas/schema-versions.json"
        $versions[$version] | Should -Be $hash -Because "$Name.schema.json changed but its schemaVersion is still $version. Bump the schemaVersion const and the producer, then record the new version's hash ($hash)"
    }

    It 'lists no schema that does not exist' {
        foreach ($name in $script:lock.schemas.Keys) {
            Test-Path -Path (Join-Path -Path $script:src -ChildPath "schemas/$name.schema.json") | Should -BeTrue -Because "schema-versions.json lists '$name'"
        }
    }

    Context 'producers write the version their schema declares' {
        It 'Export-AssessmentBridgeJson writes the bridge schemaVersion' {
            $want = (Get-Content -Path (Join-Path $script:src 'schemas/assessment-bridge.schema.json') -Raw | ConvertFrom-Json).properties.schemaVersion.const
            $code = Get-Content -Path (Join-Path $script:src 'Common/Export-AssessmentBridgeJson.ps1') -Raw
            $code | Should -Match ("schemaVersion\s*=\s*'" + [regex]::Escape($want) + "'")
        }

        It 'Build-ReportData writes the REPORT_DATA schemaVersion' {
            $want = (Get-Content -Path (Join-Path $script:src 'schemas/report-data.schema.json') -Raw | ConvertFrom-Json).properties.schemaVersion.const
            $code = Get-Content -Path (Join-Path $script:src 'Common/Build-ReportData.ps1') -Raw
            $code | Should -Match ("schemaVersion\s*=\s*'" + [regex]::Escape($want) + "'")
        }

        It 'the assessor panel exports the decisions schemaVersion' {
            $want = (Get-Content -Path (Join-Path $script:src 'schemas/assessment-decisions.schema.json') -Raw | ConvertFrom-Json).properties.schemaVersion.const
            $code = Get-Content -Path (Join-Path $script:src 'assets/assessor-workflow.jsx') -Raw
            $code | Should -Match ("schemaVersion:\s*'" + [regex]::Escape($want) + "'")
        }
    }
}
