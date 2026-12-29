<#
.SYNOPSIS
    Reads the settings that show whether some paid Microsoft 365 features are in use.
.DESCRIPTION
    Covers features that no security check looks at (#1399). One run reads one service,
    because a collector can hold one connection:

        ExchangeOnline  Safe Documents, Privileged Access Management, Customer Key
        Purview         Records Management, Audit (Premium)
        Graph           Remote Help, Endpoint Privilege Management

    Returns states and counts only: no policy, label, group or key names.
    Get-FeatureAdoption turns them into a result.

    A read that fails gives a row that says so, instead of a zero. Many tenants do not
    have these licenses, and then a cmdlet can be missing, so that is not a warning.

    The Graph part needs DeviceManagementConfiguration.Read.All.
.PARAMETER Service
    The service to read.
.EXAMPLE
    PS> .\ValueOpportunity\Get-FeatureSetting.ps1 -Service Purview

    Counts record labels and your own audit retention policies.
.NOTES
    M365 Assess - Value Opportunity
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('ExchangeOnline', 'Purview', 'Graph')]
    [string]$Service
)

$ErrorActionPreference = 'Stop'

function ConvertTo-FeatureSettingRow {
    <#
        Runs one read. It returns State (On or Off), or Count and Total: how many are
        active, and how many exist.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$FeatureId,
        [Parameter(Mandatory)][string]$Signal,
        [Parameter(Mandatory)][scriptblock]$Read
    )
    $row = [ordered]@{ FeatureId = $FeatureId; Signal = $Signal; State = ''; Count = ''; Total = ''; DataStatus = 'Read'; Detail = '' }
    try {
        $answer = & $Read
        foreach ($name in $answer.Keys) { $row[$name] = $answer[$name] }
        if ($answer.ContainsKey('State') -and -not $answer.State) { throw 'The setting was not in the answer.' }
    }
    catch {
        $row.DataStatus = 'Not read'
        $row.Detail = ("$($_.Exception.Message)" -split "`r?`n")[0]
        Write-Verbose "Could not read '$Signal': $($_.Exception.Message)"
    }
    [PSCustomObject]$row
}

switch ($Service) {
    'ExchangeOnline' {
        ConvertTo-FeatureSettingRow -FeatureId 'safe-documents' -Signal 'Safe Documents' -Read {
            $policy = Get-AtpPolicyForO365 -ErrorAction Stop | Select-Object -First 1
            @{ State = switch ($policy.EnableSafeDocs) { $true { 'On' } $false { 'Off' } } }
        }
        # Text such as "Enabled:True; Mode:Default; AdminGroup:...; ApprovalPolicyCount:5". The
        # switch can be on in a tenant that never set this up, so the approvers and the number
        # of policies count too. The name of the group is not kept.
        ConvertTo-FeatureSettingRow -FeatureId 'privileged-access-management' -Signal 'Approval for privileged tasks' -Read {
            $access = "$((Get-OrganizationConfig -ErrorAction Stop).ElevatedAccessControl)"
            $answer = @{ State = if ($access -match '\bEnabled\s*[:=]\s*(True|Enabled)\b') { 'On' } elseif ($access -match '\bEnabled\s*[:=]\s*(False|Disabled)\b') { 'Off' } }
            if ($access -match '\bApprovalPolicyCount\s*[:=]\s*(\d+)') { $answer.Count = $answer.Total = [int]$Matches[1] }
            $answer
        }
        ConvertTo-FeatureSettingRow -FeatureId 'privileged-access-management' -Signal 'Default approvers' -Read {
            $access = "$((Get-OrganizationConfig -ErrorAction Stop).ElevatedAccessControl)"
            @{ State = if ($access -match '\bAdminGroup\s*[:=]\s*[^;\s]') { 'On' } elseif ($access -match '\bAdminGroup\s*[:=]') { 'Off' } }
        }
        ConvertTo-FeatureSettingRow -FeatureId 'customer-key' -Signal 'Policies for all Microsoft 365 data' -Read {
            $assigned = @(Get-M365DataAtRestEncryptionPolicyAssignment -ErrorAction Stop | Where-Object { $_ }).Count
            @{ Count = $assigned; Total = $assigned }
        }
        ConvertTo-FeatureSettingRow -FeatureId 'customer-key' -Signal 'Policies for mailboxes' -Read {
            $policies = @(Get-DataEncryptionPolicy -ErrorAction Stop | Where-Object { $_ })
            @{ Count = @($policies | Where-Object { $_.Enabled -ne $false }).Count; Total = $policies.Count }
        }
    }
    'Purview' {
        ConvertTo-FeatureSettingRow -FeatureId 'records-management' -Signal 'Labels that declare records' -Read {
            $labels = @(Get-ComplianceTag -ErrorAction Stop | Where-Object { $_ })
            @{ Count = @($labels | Where-Object { $_.IsRecordLabel -eq $true }).Count; Total = $labels.Count }
        }
        ConvertTo-FeatureSettingRow -FeatureId 'audit-premium' -Signal 'Own audit retention policies' -Read {
            $policies = @(Get-UnifiedAuditLogRetentionPolicy -ErrorAction Stop | Where-Object { $_ })
            @{ Count = @($policies | Where-Object { $_.Enabled -ne $false }).Count; Total = $policies.Count }
        }
    }
    'Graph' {
        if (-not (Assert-GraphConnection)) { return }
        . (Join-Path -Path $PSScriptRoot -ChildPath '../Common/Invoke-SafeGraphRequest.ps1')

        ConvertTo-FeatureSettingRow -FeatureId 'remote-help' -Signal 'Remote Help' -Read {
            # Two test tenants refused this with the documented permission granted. A missing
            # permission shows in the next read, so a refusal here is not worth a warning.
            $settings = Invoke-SafeGraphRequest -Method GET -Uri '/beta/deviceManagement/remoteAssistanceSettings' -ExpectedStatus 403
            @{ State = switch ($settings['remoteAssistanceState']) { 'enabled' { 'On' } 'disabled' { 'Off' } } }
        }
        ConvertTo-FeatureSettingRow -FeatureId 'endpoint-privilege-management' -Signal 'Endpoint Privilege Management policies' -Read {
            $answer = Invoke-SafeGraphRequest -Method GET -Uri '/beta/deviceManagement/configurationPolicies?$select=id,isAssigned,templateReference' -ExpectCollection
            $policies = @($answer['value'] | Where-Object { $_ -and $_['templateReference'] -and $_['templateReference']['templateFamily'] -eq 'endpointSecurityEndpointPrivilegeManagement' })
            @{ Count = @($policies | Where-Object { $_['isAssigned'] }).Count; Total = $policies.Count }
        }
    }
}
