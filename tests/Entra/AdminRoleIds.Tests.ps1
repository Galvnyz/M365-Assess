# Role template IDs are typed by hand in several collectors. A wrong one drops a
# role from a check without an error, so every ID is compared with the published list.
BeforeDiscovery {
    $sourceRoot = "$PSScriptRoot/../../src/M365-Assess"
    # https://learn.microsoft.com/entra/identity/role-based-access-control/permissions-reference
    $published = @{
        'Application Administrator'               = '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'
        'Authentication Administrator'            = 'c4e39bd9-1100-46d3-8c65-fb160da0071f'
        'Billing Administrator'                   = 'b0f54661-2d74-4c50-afa3-1ec803f12efe'
        'Cloud Application Administrator'         = '158c047a-c907-4556-b7ef-446551a6b5f7'
        'Conditional Access Administrator'        = 'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9'
        'Directory Synchronization Accounts'      = 'd29b2b05-8046-44ba-8758-1e26182fcf32'
        'Dynamics 365 Administrator'              = '44367163-eba1-44c3-98af-f5787879f96a'
        'Exchange Administrator'                  = '29232cdf-9323-42fd-ade2-1d097af3e4de'
        'Fabric Administrator'                    = 'a9ea8996-122f-4c74-9520-8edcd192826c'
        'Global Administrator'                    = '62e90394-69f5-4237-9190-012177145e10'
        'Global Reader'                           = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'
        'Groups Administrator'                    = 'fdd7a751-b60b-444a-984c-02652fe8fa1c'
        'Helpdesk Administrator'                  = '729827e3-9c14-49f7-bb1b-9608f156bbb8'
        'Intune Administrator'                    = '3a2c62db-5318-420d-8d74-23affee5d9d5'
        'Password Administrator'                  = '966707d0-3269-4727-9be2-8c3a10f19b9d'
        'Power Platform Administrator'            = '11648597-926c-4cf3-9c36-bcebb0ba8dcc'
        'Privileged Authentication Administrator' = '7be44c8a-adaf-4e2a-84d6-ab2649e08a13'
        'Privileged Role Administrator'           = 'e8611ab8-c189-46e8-94e1-60213ab1f814'
        'Security Administrator'                  = '194ae4cb-b126-40b2-bd5b-6091b380977d'
        'Security Reader'                         = '5d6b6bb7-de71-4623-b4af-96380a352509'
        'SharePoint Administrator'                = 'f28a1f50-f6e7-4571-818b-6a12f2af6b6c'
        'Teams Administrator'                     = '69091246-20e8-4a56-aa4d-066075b2a7a8'
        'User Administrator'                      = 'fe930be7-5e62-47db-91af-98c3a49a38b1'
    }

    $uses = [System.Collections.Generic.List[hashtable]]::new()
    # 'guid'  # Role name   and   'guid' = 'Role name'
    $pattern = "'(?<id>[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})'\s*(?:#\s*|=\s*')(?<name>[A-Za-z0-9 ]+?)\s*(?:'|$)"
    foreach ($file in Get-ChildItem -Path $sourceRoot -Filter '*.ps1' -Recurse) {
        foreach ($hit in Select-String -Path $file.FullName -Pattern $pattern) {
            $name = $hit.Matches[0].Groups['name'].Value
            if (-not $published.ContainsKey($name)) { continue }
            $uses.Add(@{ Source = "$($file.Name):$($hit.LineNumber)"; Name = $name; Id = $hit.Matches[0].Groups['id'].Value; Expected = $published[$name] })
        }
    }
    $tiers = Get-Content -Path "$sourceRoot/controls/role-tiers.json" -Raw | ConvertFrom-Json
    foreach ($tier in $tiers.tiers.PSObject.Properties) {
        foreach ($role in $tier.Value.roles.PSObject.Properties) {
            $uses.Add(@{ Source = 'role-tiers.json'; Name = $role.Value; Id = $role.Name; Expected = $published[$role.Value] })
        }
    }
}

Describe 'Entra role template IDs' {
    It 'finds the role lists in the collectors' -ForEach @(@{ Count = $uses.Count }) {
        $Count | Should -BeGreaterThan 50
    }
    It '<Source> has the published ID for <Name>' -ForEach $uses {
        $Id | Should -Be $Expected
    }
}
