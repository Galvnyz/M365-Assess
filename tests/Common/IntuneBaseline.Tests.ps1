# Synthetic settings only. Never paste content from a CIS build kit here.
BeforeAll {
    . "$PSScriptRoot/../../src/M365-Assess/Common/IntuneBaseline.ps1"

    function New-ChoiceSetting {
        param([string]$Id, [string]$Option, [object[]]$Children = @())
        @{ settingInstance = @{ settingDefinitionId = $Id; choiceSettingValue = @{ value = "${Id}_$Option"; children = $Children } } }
    }
    function New-SimpleSetting {
        param([string]$Id, $Value)
        @{ settingInstance = @{ settingDefinitionId = $Id; simpleSettingValue = @{ value = $Value } } }
    }
    function New-ListSetting {
        param([string]$Id, [string[]]$Value)
        @{ settingInstance = @{ settingDefinitionId = $Id; simpleSettingCollectionValue = @($Value | ForEach-Object { @{ value = $_ } }) } }
    }
    function New-Policy {
        param([string]$Name, [object[]]$Settings, [bool]$Assigned = $true)
        [pscustomobject]@{ Name = $Name; Assigned = $Assigned; Settings = $Settings }
    }
    function Get-Configured {
        param([hashtable]$Setting)
        @(Get-IntuneSettingValue -Instance $Setting.settingInstance)[0]
    }
}

Describe 'Get-IntuneSettingValue' {
    It 'keeps only the option of a choice and ignores letter case' {
        $value = Get-Configured (New-ChoiceSetting -Id 'Device_Test_Firewall' -Option '1')
        $value.Id | Should -Be 'device_test_firewall'
        $value.Values | Should -Be @('1')
    }

    It 'returns settings nested under a choice' {
        $child = @{ settingDefinitionId = 'device_test_child'; simpleSettingValue = @{ value = 15 } }
        $all = @(Get-IntuneSettingValue -Instance (New-ChoiceSetting -Id 'device_test_parent' -Option '1' -Children $child).settingInstance)
        $all.Id | Should -Be @('device_test_parent', 'device_test_child')
        $all[1].Values | Should -Be @('15')
    }

    It 'keeps the entries of a group collection apart' {
        $entry = { param($Key, $Value) @{ children = @(
            @{ settingDefinitionId = 'device_test_key'; simpleSettingValue = @{ value = $Key } }
            @{ settingDefinitionId = 'device_test_value'; simpleSettingValue = @{ value = $Value } }
        ) } }
        $instance = @{ settingDefinitionId = 'device_test_list'; groupSettingCollectionValue = @((& $entry 'a' '1'), (& $entry 'b' '2')) }
        $all = @(Get-IntuneSettingValue -Instance $instance)
        $all[0].Entries.Count | Should -Be 2
        $all[0].Entries[1][0].Values | Should -Be @('b')
        $all.Count | Should -Be 5
    }
}

Describe 'Test-BaselineValue' {
    It 'evaluates <Op> with <Values> as <Expected>' -ForEach @(
        @{ Op = 'in'; Test = @{ values = @('1', '2') }; Values = @('2'); Expected = $true }
        @{ Op = 'in'; Test = @{ values = @('1') }; Values = @('0'); Expected = $false }
        @{ Op = 'in'; Test = @{ values = @('1') }; Values = @(); Expected = $false }
        @{ Op = 'notIn'; Test = @{ values = @('0') }; Values = @('1'); Expected = $true }
        @{ Op = 'notIn'; Test = @{ values = @('0') }; Values = @('0'); Expected = $false }
        @{ Op = 'equals'; Test = @{ value = 'Guest2' }; Values = @('Guest2'); Expected = $true }
        @{ Op = 'range'; Test = @{ min = 1; max = 900 }; Values = @('900'); Expected = $true }
        @{ Op = 'range'; Test = @{ min = 1; max = 900 }; Values = @('0'); Expected = $false }
        @{ Op = 'range'; Test = @{ min = 14 }; Values = @('20'); Expected = $true }
        @{ Op = 'range'; Test = @{ min = 14 }; Values = @('many'); Expected = $false }
        @{ Op = 'notEmpty'; Test = @{ except = @('Administrator') }; Values = @('LocalOwner'); Expected = $true }
        @{ Op = 'notEmpty'; Test = @{ except = @('Administrator') }; Values = @('administrator'); Expected = $false }
        @{ Op = 'includes'; Test = @{ items = @(, @('*S-1-1', 'Alpha')) }; Values = @('alpha', 'Beta'); Expected = $true }
        @{ Op = 'setEquals'; Test = @{ items = @(, @('*S-1-1', 'Alpha')) }; Values = @('alpha', 'Beta'); Expected = $false }
        @{ Op = 'setEquals'; Test = @{ items = @(, @('*S-1-1', 'Alpha')) }; Values = @('*S-1-1'); Expected = $true }
        @{ Op = 'setEquals'; Test = @{ items = @() }; Values = @('<![CDATA[]]>'); Expected = $true }
        @{ Op = 'setEquals'; Test = @{ items = @() }; Values = @('Alpha'); Expected = $false }
    ) {
        $rule = [pscustomobject](@{ op = $Op } + $Test)
        Test-BaselineValue -Test $rule -Setting ([pscustomobject]@{ Values = $Values; Entries = @() }) | Should -Be $Expected
    }

    It 'reads one property of a JSON value' {
        $rule = [pscustomobject]@{ op = 'jsonProperty'; path = @('outer', 'mode'); values = @('on') }
        Test-BaselineValue -Test $rule -Setting ([pscustomobject]@{ Values = @('{"outer":{"mode":"on"}}') }) | Should -BeTrue
        Test-BaselineValue -Test $rule -Setting ([pscustomobject]@{ Values = @('{"outer":"on"}') }) | Should -BeFalse
        Test-BaselineValue -Test $rule -Setting ([pscustomobject]@{ Values = @('not json') }) | Should -BeFalse
    }

    It 'needs every key of a keyed list to hold the required text' {
        $rule = [pscustomobject]@{
            op = 'keyedIncludes'; keys = @('\\*\ONE', '\\*\TWO'); include = @('Sign=1')
            keySettingDefinitionId = 'device_test_key'; valueSettingDefinitionId = 'device_test_value'
        }
        $entry = { param($Key, $Value) , @(
            [pscustomobject]@{ Id = 'device_test_key'; Values = @($Key) }
            [pscustomobject]@{ Id = 'device_test_value'; Values = @($Value) }
        ) }
        $both = [pscustomobject]@{ Values = @(); Entries = @((& $entry '\\*\ONE' 'sign=1, Extra=1'), (& $entry '\\*\TWO' 'Sign=1')) }
        $half = [pscustomobject]@{ Values = @(); Entries = @((& $entry '\\*\ONE' 'Sign=1'), (& $entry '\\*\TWO' 'Sign=0')) }
        Test-BaselineValue -Test $rule -Setting $both | Should -BeTrue
        Test-BaselineValue -Test $rule -Setting $half | Should -BeFalse
    }

    It 'throws on an operator it does not know' {
        { Test-BaselineValue -Test ([pscustomobject]@{ op = 'someday' }) -Setting ([pscustomobject]@{ Values = @('1') }) } |
            Should -Throw '*someday*'
    }
}

Describe 'Get-BaselineResult' {
    BeforeAll {
        $script:rule = [pscustomobject]@{
            evaluation = 'settingsCatalog'; settingDefinitionId = 'device_test_firewall'
            test = [pscustomobject]@{ op = 'in'; values = @('1') }
        }
        $script:good = New-ChoiceSetting -Id 'device_test_firewall' -Option '1'
        $script:bad = New-ChoiceSetting -Id 'device_test_firewall' -Option '0'
    }

    It 'passes when every assigned policy sets the passing value' {
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' $good), (New-Policy 'Two' $good)
        $result = Get-BaselineResult -Rule $rule -Index $index
        $result.Status | Should -Be 'Pass'
        $result.Policies | Should -Be 'One; Two'
    }

    It 'fails when the assigned policy sets another value, and shows the option name' {
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' $bad)
        $result = Get-BaselineResult -Rule $rule -Index $index -OptionName @{ 'device_test_firewall_0' = 'Disabled' }
        $result.Status | Should -Be 'Fail'
        $result.CurrentValue | Should -Be 'Disabled'
    }

    It 'warns when assigned policies disagree, and names the one to fix' {
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' $good), (New-Policy 'Two' $bad)
        $result = Get-BaselineResult -Rule $rule -Index $index
        $result.Status | Should -Be 'Warning'
        $result.Reason | Should -Match 'Two'
        $result.Reason | Should -Not -Match 'One'
    }

    It 'asks for a review when nothing in Intune sets it' {
        $result = Get-BaselineResult -Rule $rule -Index @{}
        $result.Status | Should -Be 'Review'
        $result.Reason | Should -Match 'Group Policy'
    }

    It 'does not count an unassigned policy, and names it' {
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'Draft' $good $false)
        $result = Get-BaselineResult -Rule $rule -Index $index
        $result.Status | Should -Be 'Review'
        $result.Reason | Should -Match 'not assigned to anyone: Draft'
    }

    It 'ignores an unassigned policy with a wrong value' {
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'Live' $good), (New-Policy 'Draft' $bad $false)
        (Get-BaselineResult -Rule $rule -Index $index).Status | Should -Be 'Pass'
    }

    It 'accepts the user version of a setting only where the catalog does' {
        $user = New-ChoiceSetting -Id 'user_test_firewall' -Option '1'
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' $user)
        (Get-BaselineResult -Rule $rule -Index $index).Status | Should -Be 'Review'
        (Get-BaselineResult -Rule $rule -Index $index -UserScope $true).Status | Should -Be 'Pass'
    }

    It 'accepts an alternate setting' {
        $alternate = $rule.PSObject.Copy()
        $alternate | Add-Member -NotePropertyName alternateSettingDefinitionIds -NotePropertyValue @('device_test_firewall2')
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' (New-ChoiceSetting -Id 'device_test_firewall2' -Option '1'))
        (Get-BaselineResult -Rule $alternate -Index $index).Status | Should -Be 'Pass'
    }

    It 'fails an enabled setting whose child has the wrong value' {
        $parent = $rule.PSObject.Copy()
        $parent | Add-Member -NotePropertyName childTest -NotePropertyValue ([pscustomobject]@{ op = 'in'; values = @('1') })
        $child = { param($Option) @{ settingDefinitionId = 'device_test_child'; choiceSettingValue = @{ value = "device_test_child_$Option"; children = @() } } }
        $status = foreach ($option in '1', '0') {
            $setting = New-ChoiceSetting -Id 'device_test_firewall' -Option '1' -Children (& $child $option)
            (Get-BaselineResult -Rule $parent -Index (Get-IntuneSettingIndex -Policy (New-Policy 'One' $setting))).Status
        }
        $status | Should -Be @('Pass', 'Fail')
    }

    It 'shows an empty user right as no one' {
        $right = [pscustomobject]@{
            evaluation = 'settingsCatalog'; settingDefinitionId = 'device_test_right'
            test = [pscustomobject]@{ op = 'setEquals'; items = @() }
        }
        $index = Get-IntuneSettingIndex -Policy (New-Policy 'One' (New-ListSetting 'device_test_right' '<![CDATA[]]>'))
        $result = Get-BaselineResult -Rule $right -Index $index
        $result.Status | Should -Be 'Pass'
        $result.CurrentValue | Should -Be 'No one'
    }

    It 'explains a recommendation that Intune cannot show' {
        $manual = [pscustomobject]@{ evaluation = 'manual'; manualReason = 'Set by a script.' }
        $result = Get-BaselineResult -Rule $manual -Index @{}
        $result.Status | Should -Be 'Review'
        $result.Reason | Should -Be 'Set by a script.'
    }

    It 'needs an assigned compliance policy that requires the setting' {
        $compliance = [pscustomobject]@{
            evaluation = 'compliancePolicy'; compliancePolicyProperty = 'secureBootEnabled'
            test = [pscustomobject]@{ op = 'equals'; value = $true }
        }
        $policy = { param($Name, $Value, $Assigned) [pscustomobject]@{ Name = $Name; Assigned = $Assigned; Properties = @{ secureBootEnabled = $Value } } }
        $on = & $policy 'On' $true $true
        $off = & $policy 'Off' $false $true
        $draft = & $policy 'Draft' $true $false
        (Get-BaselineResult -Rule $compliance -Index @{} -CompliancePolicy $on, $off).Status | Should -Be 'Pass'
        (Get-BaselineResult -Rule $compliance -Index @{} -CompliancePolicy $off, $draft).Status | Should -Be 'Fail'
        (Get-BaselineResult -Rule $compliance -Index @{} -CompliancePolicy @()).Reason | Should -Match 'No Windows compliance policy is assigned'
    }

    It 'throws on an evaluation it does not know' {
        { Get-BaselineResult -Rule ([pscustomobject]@{ evaluation = 'someday' }) -Index @{} } | Should -Throw '*someday*'
    }
}

Describe 'Get-BaselineSummary' {
    It 'is <Expected> for <Statuses>' -ForEach @(
        @{ Statuses = @('Pass', 'Pass'); Expected = 'Pass'; Percent = 100 }
        @{ Statuses = @('Pass', 'Review'); Expected = 'Review'; Percent = 50 }
        @{ Statuses = @('Pass', 'Review', 'Warning'); Expected = 'Warning'; Percent = 33 }
        @{ Statuses = @('Pass', 'Review', 'Warning', 'Fail'); Expected = 'Fail'; Percent = 25 }
    ) {
        $summary = Get-BaselineSummary -Result @($Statuses | ForEach-Object { [pscustomobject]@{ Status = $_ } })
        $summary.Status | Should -Be $Expected
        $summary.Percent | Should -Be $Percent
    }

    It 'never rounds up to 100 percent' {
        $rows = @(1..299 | ForEach-Object { [pscustomobject]@{ Status = 'Pass' } }) + [pscustomobject]@{ Status = 'Review' }
        (Get-BaselineSummary -Result $rows).Percent | Should -Be 99
    }
}
