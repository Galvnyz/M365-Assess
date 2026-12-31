BeforeDiscovery {
    Set-StrictMode -Version Latest
}

# Fix steps in the report come from the collector text, while the registry carries paths that
# CheckID checked against Microsoft Learn (#1387). Microsoft moves its admin center menus, so a
# path that only one side knows about is a path nobody checked. This compares the portal and
# the two menus after it. Deeper steps are free text.
#
# When this fails, use the path in controls/registry.json (remediation.portal.path). If the
# registry has no path for that page, check it on Microsoft Learn and add it to $script:extraPaths.
Describe 'Admin center paths in the fix steps (#1387)' {
    BeforeAll {
        $script:srcRoot = Join-Path -Path $PSScriptRoot -ChildPath '../../src/M365-Assess' | Resolve-Path
        $script:portals = @(
            'Entra admin center', 'Defender portal', 'Purview portal', 'Intune admin center', 'Exchange admin center',
            'SharePoint admin center', 'Teams admin center', 'Microsoft 365 admin center', 'Microsoft 365 Apps admin center',
            'Power Platform admin center', 'Fabric admin portal'
        )
        # Names of portals that Microsoft retired or renamed.
        $script:retiredPortals = 'Security admin center', 'compliance portal', 'M365 admin center', 'Microsoft 365 Defender', 'Azure portal'

        # Pages that no registry path names, checked on Microsoft Learn.
        $script:extraPaths = @(
            'Defender portal > Incidents & alerts > Alerts'
            'Defender portal > Email & collaboration > Attack simulation training'
            'Entra admin center > ID Protection'
            'Entra admin center > Entra ID > Agents'
            'Entra admin center > Entra ID > Mobility'
            'Exchange admin center > Mail flow > Connectors'
            'Microsoft 365 admin center > Reports > Usage > Exchange > EWS usage'
            'Exchange admin center > Organization > Sharing'
            'Exchange admin center > Recipients > Groups'
            'Intune admin center > Devices > By platform'
            'Intune admin center > Endpoint security > Endpoint Privilege Management'
            'Intune admin center > Tenant administration > Remote Help'
            'Intune admin center > Tenant administration > Windows Autopatch'
            'Microsoft 365 admin center > Agents'
            'Microsoft 365 admin center > Reports > Usage'
            'Microsoft 365 admin center > Settings > Partner relationships'
            'Purview portal > Settings > Roles and scopes'
            'Purview portal > Solutions > eDiscovery'
            'Purview portal > Solutions > Insider Risk Management'
            'Purview portal > Solutions > Records Management'
        )

        # The portal and the two menus after it, without the words that follow a menu name.
        function Get-PathStart {
            param([string]$Path)
            $steps = @($Path -split ' > ' | ForEach-Object { ($_ -split '[.,:;''"()]|\s-\s')[0].Trim() } | Where-Object { $_ })
            ($steps | Select-Object -First 3) -join ' > '
        }

        $portalPattern = ($script:portals | Sort-Object -Property Length -Descending | ForEach-Object { [regex]::Escape($_) }) -join '|'
        $script:pathPattern = "(?:$portalPattern) > [^'`"\r\n]+"

        $registry = Get-Content -Path (Join-Path $script:srcRoot 'controls/registry.json') -Raw | ConvertFrom-Json
        $script:known = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($check in $registry.checks) {
            $remediation = $check.PSObject.Properties['remediation']
            $portal = if ($remediation -and $remediation.Value) { $remediation.Value.PSObject.Properties['portal'] }
            $found = if ($portal -and $portal.Value) { [regex]::Match($portal.Value.path, $script:pathPattern) }
            if ($found -and $found.Success) { $null = $script:known.Add((Get-PathStart $found.Value)) }
        }
        foreach ($path in $script:extraPaths) { $null = $script:known.Add($path) }

        $script:lines = Get-ChildItem -Path $script:srcRoot -Recurse -Filter '*.ps1' | Select-String -Pattern ' > '
    }

    It 'reads paths from the registry and from the collectors' {
        $script:known.Count | Should -BeGreaterThan 50
        @($script:lines | Where-Object Line -Match $script:pathPattern).Count | Should -BeGreaterThan 200
    }

    It 'names no portal that Microsoft retired' {
        $retired = ($script:retiredPortals | ForEach-Object { [regex]::Escape($_) }) -join '|'
        $hits = $script:lines | Where-Object Line -CMatch "(?:$retired) > " | ForEach-Object { "$($_.Filename):$($_.LineNumber)" }
        $hits | Should -BeNullOrEmpty
    }

    It 'uses only menus that the registry or the checked list knows' {
        $unknown = foreach ($line in $script:lines) {
            foreach ($match in [regex]::Matches($line.Line, $script:pathPattern)) {
                $start = Get-PathStart $match.Value
                # A path that a variable completes has the menu names in that variable.
                if ($start -match '\$') { continue }
                $parts = $start -split ' > '
                # A menu on its own ("... > Entra ID > Users.") needs one path that begins with it.
                $isKnown = $script:known.Contains($start) -or $script:known.Contains(($parts | Select-Object -First 2) -join ' > ') -or
                    @($script:known | Where-Object { $_ -like "$start > *" }).Count -gt 0
                if (!$isKnown) { "$($line.Filename):$($line.LineNumber) $start" }
            }
        }
        $unknown | Should -BeNullOrEmpty -Because 'each path has to be one that was checked against Microsoft Learn'
    }
}
