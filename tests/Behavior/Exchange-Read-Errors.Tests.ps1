BeforeDiscovery {
    $script:srcRoot = Join-Path $PSScriptRoot '../../src/M365-Assess'
    $files = @(Get-ChildItem -Path $script:srcRoot -Recurse -Filter '*.ps1' | ForEach-Object {
        @{ Name = $_.Name; Path = $_.FullName }
    })
}

Describe 'Exchange reads report their errors' {
    # Exchange cmdlets are module functions: they do not see the calling script's
    # $ErrorActionPreference, so a failed read is only catchable with -ErrorAction Stop.
    It '<Name> sets ErrorAction on every Exchange read' -ForEach $files {
        $cmdlets = 'Get-AcceptedDomain', 'Get-AntiPhishPolicy', 'Get-DistributionGroup', 'Get-DistributionGroupMember',
            'Get-DkimSigningConfig', 'Get-EXOMailbox', 'Get-HostedContentFilterPolicy', 'Get-InboundConnector',
            'Get-MailboxPermission', 'Get-MalwareFilterPolicy', 'Get-OutboundConnector', 'Get-RecipientPermission',
            'Get-TransportRule', 'Get-UnifiedGroup'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $calls = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) |
            Where-Object { $_.GetCommandName() -in $cmdlets }
        $silent = @($calls | Where-Object {
            $elements = $_.CommandElements
            -not ($elements | Where-Object {
                ($_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -in 'ErrorAction', 'EA') -or
                ($_ -is [System.Management.Automation.Language.VariableExpressionAst] -and $_.Splatted)
            })
        } | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Extent.Text)" })
        $silent | Should -BeNullOrEmpty
    }
}

Describe 'Get-GroupInventory with a real module' {
    BeforeAll {
        $script:collector = Join-Path $PSScriptRoot '../../src/M365-Assess/Inventory/Get-GroupInventory.ps1'
        # A real module, not a Pester mock: mocks inherit the caller's preference
        # and would hide the bug these tests are about.
        $script:module = New-Module -Name ExchangeReadFixture -ScriptBlock {
            $script:FailAll = $false
            $script:FailPlain = $false
            $script:Group = [PSCustomObject]@{ DisplayName = 'Fixture'; PrimarySmtpAddress = 'fixture@contoso.com'; GroupMemberCount = 3; GroupExternalMemberCount = 1 }
            function Set-Fixture { param([bool]$All, [bool]$Plain, $Count) $script:FailAll = $All; $script:FailPlain = $Plain; $script:Group.GroupMemberCount = $Count }
            function Get-OrganizationConfig { [CmdletBinding()] param() [PSCustomObject]@{ DisplayName = 'Contoso' } }
            function Get-DistributionGroup { [CmdletBinding()] param($ResultSize) }
            function Get-DistributionGroupMember { [CmdletBinding()] param($Identity, $ResultSize) }
            function Get-UnifiedGroup {
                [CmdletBinding()] param($ResultSize, [switch]$IncludeAllProperties)
                if (($IncludeAllProperties -and $script:FailAll) -or (-not $IncludeAllProperties -and $script:FailPlain)) {
                    Write-Error 'Fixture read failed'
                    return
                }
                $script:Group
            }
        } | Import-Module -Global -PassThru -Force
    }
    AfterAll { Remove-Module -Name ExchangeReadFixture -Force -ErrorAction SilentlyContinue }

    It 'Falls back to the plain read when reading all properties fails' {
        Set-Fixture -All $true -Plain $false -Count 3
        $output = @(& $collector 3>&1 2>$null)
        $output.Count | Should -Be 1
        $output[0].GroupType | Should -Be 'M365Group'
        $output[0].MemberCount | Should -Be 3
    }

    It 'Warns when the groups cannot be read at all' {
        Set-Fixture -All $true -Plain $true -Count 3
        $output = @(& $collector 3>&1 2>$null)
        $output.Count | Should -Be 1
        $output[0] | Should -BeOfType [System.Management.Automation.WarningRecord]
        $output[0].Message | Should -Match 'Failed to retrieve Microsoft 365 groups'
    }

    It 'Shows N/A and warns when member counts are missing' {
        Set-Fixture -All $false -Plain $false -Count $null
        $output = @(& $collector 3>&1 2>$null)
        @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count | Should -Be 1
        ($output | Where-Object { $_ -isnot [System.Management.Automation.WarningRecord] }).MemberCount | Should -Be 'N/A'
    }
}
