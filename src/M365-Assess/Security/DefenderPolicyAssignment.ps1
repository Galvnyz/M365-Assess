# -------------------------------------------------------------------
# Defender -- custom policy assignment (#1050)
# Pure functions, dot-sourced by Get-DefenderSecurityConfig.ps1 before the
# check fragments. Uses the shared-scope Add-Setting.
# -------------------------------------------------------------------
# ------------------------------------------------------------------
# Custom policy assignment (#1050)
# A custom anti-phish, anti-spam, anti-malware, Safe Links or Safe Attachments
# policy only acts on mail through its rule. A policy with no rule, or a
# disabled one, protects nobody and must not earn Pass rows; a policy whose
# rule targets a few recipients is labelled with that scope.
# ------------------------------------------------------------------
function Get-DefenderPolicyAssignment {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RuleCommand,
        [Parameter(Mandatory)][string]$PolicyProperty
    )
    # $null means the rules could not be read, so assignment is unknown.
    if (-not (Get-Command -Name $RuleCommand -ErrorAction SilentlyContinue)) { return $null }
    try { $rules = @(& $RuleCommand -ErrorAction Stop) }
    catch {
        Write-Verbose "Could not read $RuleCommand : $_"
        return $null
    }
    $map = @{}
    foreach ($rule in $rules) {
        if (-not $rule) { continue }
        $policyName = [string]$rule.$PolicyProperty
        if (-not $policyName) { continue }
        $map[$policyName] = [PSCustomObject]@{
            Enabled = ("$($rule.State)" -eq 'Enabled')
            Scope   = Get-DefenderRuleScope -Rule $rule
        }
    }
    $map
}

function Get-DefenderRuleScope {
    <#
    .SYNOPSIS
        Counts the users, groups and domains a rule names, as text. Empty when it names none.
    .PARAMETER Rule
        The rule, as Exchange Online returns it.
    .PARAMETER Exception
        Count the recipients that the rule leaves out instead.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)]$Rule, [switch]$Exception)
    $prefix = if ($Exception) { 'ExceptIf' } else { '' }
    $parts = foreach ($condition in @(@('SentTo', 'user'), @('SentToMemberOf', 'group'), @('RecipientDomainIs', 'domain'))) {
        $count = @($Rule."$prefix$($condition[0])" | Where-Object { $_ }).Count
        if ($count) { "$count $($condition[1])(s)" }
    }
    $parts -join ', '
}

function Get-PresetPolicyState {
    <#
    .SYNOPSIS
        Tells whether the Standard or Strict preset security policy is on, and for whom (#1409).
    .DESCRIPTION
        Turning a preset policy off keeps its rule, so only the State of the rule
        shows that it is on. A rule without conditions applies to every recipient:
        https://learn.microsoft.com/defender-office-365/preset-security-policies
    .PARAMETER Tier
        Strict or Standard.
    .PARAMETER Rule
        The rules from Get-EOPProtectionPolicyRule.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][ValidateSet('Strict', 'Standard')][string]$Tier,
        [AllowNull()][AllowEmptyCollection()][object[]]$Rule
    )
    $found = @($Rule | Where-Object { $_ -and $_.Identity -match $Tier }) | Select-Object -First 1
    if (-not $found) { return [PSCustomObject]@{ Enabled = $false; Text = "$Tier not set up" } }
    if ("$($found.State)" -ne 'Enabled') { return [PSCustomObject]@{ Enabled = $false; Text = "$Tier off" } }
    $scope = Get-DefenderRuleScope -Rule $found
    $except = Get-DefenderRuleScope -Rule $found -Exception
    [PSCustomObject]@{
        Enabled = $true
        Text    = "$Tier on for $(if ($scope) { $scope } else { 'all recipients' })$(if ($except) { ", except $except" })"
    }
}

function Test-DefenderPolicyUnassigned {
    <#
    .SYNOPSIS
        Returns $true, after recording one Info row, when a custom policy has no enabled rule.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Policy,
        $Assignments,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$CheckId
    )
    if ($Policy.IsDefault -or $Policy.IsBuiltInProtection -or $null -eq $Assignments) { return $false }
    $assignment = $Assignments[[string]$Policy.Name]
    if ($assignment -and $assignment.Enabled) { return $false }
    $state = if ($assignment) { 'its rule is disabled' } else { 'no rule applies it to any recipient' }
    $infoParams = @{
        Category         = $Category
        Setting          = "Policy ($($Policy.Name))"
        CurrentValue     = "Not applied: $state"
        RecommendedValue = 'Custom policies applied through an enabled rule'
        Status           = 'Info'
        CheckId          = $CheckId
        Remediation      = 'This policy protects no one, so its settings were not scored. Enable its rule or remove the policy.'
    }
    Add-Setting @infoParams
    return $true
}

function Get-DefenderPolicyLabel {
    <#
    .SYNOPSIS
        Policy label for a setting name, with the recipient scope of a custom policy.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Policy, $Assignments)
    if ($Policy.IsDefault) { return 'Default' }
    $label = [string]$Policy.Name
    if ($Policy.IsBuiltInProtection) { return $label }
    if ($null -eq $Assignments) { return "$label; assignment not verified" }
    $assignment = $Assignments[$label]
    if ($assignment -and $assignment.Scope) { return "$label; applies to $($assignment.Scope)" }
    $label
}
