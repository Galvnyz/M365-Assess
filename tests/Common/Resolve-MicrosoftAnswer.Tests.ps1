BeforeAll {
    $script:src = (Resolve-Path "$PSScriptRoot/../../src/M365-Assess").ProviderPath
    . "$script:src/Common/Resolve-MicrosoftAnswer.ps1"
    $script:map = Get-MicrosoftAnswerMap

    function Get-ScoreItem {
        param([string]$Id, $Points = '5', $Max = '5', [string]$Status = 'Seen by Microsoft')
        [PSCustomObject]@{ ActionName = $Id; Title = "Title of $Id"; CurrentScore = $Points; MaxScore = $Max; ImplementationStatus = $Status; ActionUrl = 'https://security.microsoft.com/x' }
    }
    function Get-Row {
        param([string]$CheckId, [string]$Status, [string]$Setting = 'Setting', [string]$Current = 'value')
        [PSCustomObject]@{ checkId = "$CheckId.1"; status = $Status; setting = $Setting; current = $Current }
    }
    function Get-Agreement {
        param([object[]]$Row, [object[]]$Item)
        Resolve-MicrosoftAnswer -Row $Row -Answer @($Item | ConvertTo-MicrosoftAnswer) -Map $script:map
    }
}

Describe 'ConvertTo-MicrosoftAnswer' {
    It 'Reads <Points> of <Max> (<Status>) as <Expected>' -ForEach @(
        @{ Points = '10'; Max = '10'; Status = ''; Expected = 'done' }
        @{ Points = '4.999999'; Max = '5'; Status = ''; Expected = 'done' }
        @{ Points = '7.49'; Max = '9'; Status = ''; Expected = 'partly' }
        @{ Points = '0'; Max = '3'; Status = 'N/A'; Expected = 'open' }
        @{ Points = '0'; Max = '3'; Status = "'User owned apps and services' is [Not Measured]"; Expected = 'unknown' }
    ) {
        $answer = Get-ScoreItem -Id 'AdminMFAV2' -Points $Points -Max $Max -Status $Status | ConvertTo-MicrosoftAnswer
        $answer.answer | Should -Be $Expected
        $answer.status | Should -Be ($Status -replace '^N/A$', '')
    }

    It 'Leaves out a row that says too little' {
        [PSCustomObject]@{ ActionName = 'AdminMFAV2'; CurrentScore = '1'; ImplementationStatus = '' } | ConvertTo-MicrosoftAnswer | Should -BeNullOrEmpty
        Get-ScoreItem -Id 'AdminMFAV2' -Max '' | ConvertTo-MicrosoftAnswer | Should -BeNullOrEmpty
        Get-ScoreItem -Id 'AdminMFAV2' -Max '0' | ConvertTo-MicrosoftAnswer | Should -BeNullOrEmpty
    }
}

Describe 'Resolve-MicrosoftAnswer' {
    It 'Says <Expected> when Microsoft has <Points> of 5 points and the check says <Status>' -ForEach @(
        @{ Points = '5'; Status = 'Pass'; Expected = 'same' }
        @{ Points = '5'; Status = 'Fail'; Expected = 'differs' }
        @{ Points = '5'; Status = 'Warning'; Expected = 'differs' }
        @{ Points = '5'; Status = 'Review'; Expected = 'none' }
        @{ Points = '0'; Status = 'Pass'; Expected = 'differs' }
        @{ Points = '0'; Status = 'Fail'; Expected = 'same' }
        @{ Points = '0'; Status = 'Unknown'; Expected = 'none' }
        @{ Points = '2'; Status = 'Pass'; Expected = 'differs' }
        @{ Points = '2'; Status = 'Warning'; Expected = 'same' }
        # A few accounts that the check leaves out on purpose.
        @{ Points = '4.9'; Status = 'Pass'; Expected = 'none' }
    ) {
        $found = Get-Agreement -Row (Get-Row 'EXO-LOCKBOX-001' $Status) -Item (Get-ScoreItem 'CustomerLockBoxEnabled' -Points $Points)
        $found.Index | Should -Be 0
        $found.Answer.agreement | Should -Be $Expected
        $found.Answer.status | Should -Be 'Seen by Microsoft'
    }

    It 'Compares nothing when Microsoft did not measure the item' {
        (Get-Agreement -Row (Get-Row 'EXO-LOCKBOX-001' 'Pass') -Item (Get-ScoreItem 'CustomerLockBoxEnabled' -Points '0' -Status 'is [Not Measured]')).Answer.agreement | Should -Be 'none'
    }

    It 'Lets one failed setting explain an item that is open' {
        $rows = (Get-Row 'EXO-MAILTIPS-001' 'Pass' 'All MailTips Enabled'), (Get-Row 'EXO-MAILTIPS-001' 'Warning' 'External Recipients Tips Enabled')
        (Get-Agreement -Row $rows -Item (Get-ScoreItem 'exo_mailtipsenabled' -Points '0')).Answer.agreement | Should -Be @('none', 'same')
    }

    It 'Blames nobody while a result of the same item is undecided' {
        $rows = (Get-Row 'EXO-MAILTIPS-001' 'Pass' 'All MailTips Enabled'), (Get-Row 'EXO-MAILTIPS-001' 'Unknown' 'External Recipients Tips Enabled')
        (Get-Agreement -Row $rows -Item (Get-ScoreItem 'exo_mailtipsenabled' -Points '0')).Answer.agreement | Should -Be @('none', 'none')
    }

    It 'Matches one setting of a check, also when the policy name has brackets' {
        $rows = (Get-Row 'DEFENDER-ANTISPAM-001' 'Pass' 'Spam Action (Team [EU])'), (Get-Row 'DEFENDER-ANTISPAM-001' 'Pass' 'High Confidence Spam Action (Team [EU])')
        $found = @(Get-Agreement -Row $rows -Item (Get-ScoreItem 'mdo_spamaction'))
        $found.Count | Should -Be 1
        $found[0].Index | Should -Be 0
    }

    Context 'Differences with a known reason' {
        It 'Explains mailbox auditing, and only when Microsoft calls it off' {
            $open = Get-Agreement -Row (Get-Row 'EXO-AUDIT-001' 'Pass') -Item (Get-ScoreItem 'exo_mailboxaudit' -Points '0')
            $open.Answer.agreement | Should -Be 'known'
            $open.Answer.reason | Should -Match 'not reliable'
            (Get-Agreement -Row (Get-Row 'EXO-AUDIT-001' 'Fail') -Item (Get-ScoreItem 'exo_mailboxaudit')).Answer.agreement | Should -Be 'differs'
        }

        It 'Explains the risk policies only when security defaults are on' {
            $item = Get-ScoreItem 'SigninRiskPolicy'
            $risk = Get-Row 'CA-SIGNINRISK-001' 'Fail'
            (Get-Agreement -Row $risk, (Get-Row 'CA-MFA-ALL-001' 'Info' -Current 'Covered by Security Defaults') -Item $item).Answer.agreement | Should -Be 'known'
            (Get-Agreement -Row $risk, (Get-Row 'CA-MFA-ALL-001' 'Fail') -Item $item).Answer.agreement | Should -Be 'differs'
            (Get-Agreement -Row $risk -Item $item).Answer.agreement | Should -Be 'differs'
        }

        It 'Explains full points for a sign-in risk policy that leaves out some accounts' {
            $some = Get-Row 'CA-SIGNINRISK-001' 'Warning' -Current 'Yes (1 policy: Policy A). Covers 247 of 249 enabled member accounts. 2 administrator(s) not covered: Account A, Account B'
            $answer = (Get-Agreement -Row $some -Item (Get-ScoreItem 'SigninRiskPolicy')).Answer
            $answer.agreement | Should -Be 'known'
            $answer.reason | Should -Match 'leaves out some accounts'
            $none = Get-Row 'CA-SIGNINRISK-001' 'Fail' -Current 'No policy acts on this risk in every case'
            (Get-Agreement -Row $none -Item (Get-ScoreItem 'SigninRiskPolicy')).Answer.agreement | Should -Be 'differs'
        }
    }

    It 'Returns nothing without items, results or a map' {
        Get-Agreement -Row (Get-Row 'EXO-LOCKBOX-001' 'Pass') -Item (Get-ScoreItem 'scid_1') | Should -BeNullOrEmpty
        Resolve-MicrosoftAnswer -Row @() -Answer @() -Map $script:map | Should -BeNullOrEmpty
        Resolve-MicrosoftAnswer -Row @(Get-Row 'EXO-LOCKBOX-001' 'Pass') -Answer @() -Map $null | Should -BeNullOrEmpty
    }
}

Describe 'controls/microsoft-answers.json' {
    BeforeAll {
        $registry = Get-Content "$script:src/controls/registry.json" -Raw | ConvertFrom-Json
        $script:checkIds = @($registry.checks.checkId)
        $script:emitted = (Get-Content "$PSScriptRoot/../Fixtures/emitted-settings.json" -Raw | ConvertFrom-Json).settings
    }

    It 'Names only checks that exist' {
        @($script:map.checks.checkId | Where-Object { $_ -notin $script:checkIds }) | Should -BeNullOrEmpty
        @($script:map | Where-Object { $_.PSObject.Properties['known'] } | ForEach-Object { $_.known } |
            Where-Object { $_.PSObject.Properties['if'] } | ForEach-Object { $_.if.checkId } | Where-Object { $_ -notin $script:checkIds }) | Should -BeNullOrEmpty
    }

    It 'Names only settings that the collectors write' {
        foreach ($check in @($script:map.checks | Where-Object { $_.PSObject.Properties['setting'] })) {
            $script:emitted.($check.checkId) | Should -Contain $check.setting -Because $check.checkId
        }
    }

    It 'Has each item and each setting once, so a result has one answer' {
        @($script:map.secureScore | Group-Object | Where-Object Count -gt 1).Name | Should -BeNullOrEmpty
        @($script:map.recommendation | Where-Object { $_ } | Group-Object | Where-Object Count -gt 1).Name | Should -BeNullOrEmpty
        $settings = foreach ($check in $script:map.checks) {
            if ($check.PSObject.Properties['setting']) { "$($check.checkId)|$($check.setting)" }
            else { foreach ($name in $script:emitted.($check.checkId)) { "$($check.checkId)|$name" } }
        }
        @($settings | Group-Object | Where-Object Count -gt 1).Name | Should -BeNullOrEmpty
    }

    It 'Gives a reason and a side for each known difference' {
        foreach ($known in @($script:map | Where-Object { $_.PSObject.Properties['known'] } | ForEach-Object { $_.known })) {
            $known.reason | Should -Not -BeNullOrEmpty
            $known.microsoft | Should -BeIn 'done', 'open'
        }
    }

    It 'Warns and compares nothing when the file cannot be read' {
        Get-MicrosoftAnswerMap -Path "$TestDrive/none.json" -WarningVariable warned -WarningAction SilentlyContinue | Should -BeNullOrEmpty
        "$warned" | Should -Match 'could not be read'
    }
}
