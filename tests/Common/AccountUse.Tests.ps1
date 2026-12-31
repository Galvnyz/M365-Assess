Describe 'Get-AccountUse' {
    BeforeAll {
        . "$PSScriptRoot/../../src/M365-Assess/Common/AccountUse.ps1"
    }

    It 'counts a successful sign-in as use and later failures as attempts' {
        $use = Get-AccountUse -SignInActivity @{
            lastSignInDateTime = '2026-12-20T08:00:00Z'; lastNonInteractiveSignInDateTime = '2026-03-01T08:00:00Z'; lastSuccessfulSignInDateTime = '2026-03-02T08:00:00Z'
        }
        $use.LastUse.ToString('yyyy-MM-ddTHH:mm') | Should -Be '2026-03-02T08:00'
        $use.LastUse.Kind | Should -Be 'Utc'
        $use.AttemptsOnly | Should -BeFalse
        $use.Text | Should -Be 'last sign-in 2026-03-02, attempts without success until 2026-12-20'
    }

    It 'does not report attempts that came within a day of the last success' {
        $use = Get-AccountUse -SignInActivity @{ lastSignInDateTime = '2026-12-20T08:00:00Z'; lastSuccessfulSignInDateTime = '2026-12-19T20:00:00Z' }
        $use.FailedUntil | Should -BeNullOrEmpty
        $use.Text | Should -Be 'last sign-in 2026-12-19'
    }

    It 'takes a success that is newer than both other dates' {
        (Get-AccountUse -SignInActivity @{ lastSignInDateTime = '2025-01-01T00:00:00Z'; lastSuccessfulSignInDateTime = '2026-12-19T20:00:00Z' }).LastAttempt.Year | Should -Be 2026
    }

    It 'says that nothing succeeded since December 2023, not that the account never signed in' {
        $use = Get-AccountUse -SignInActivity @{ lastSignInDateTime = '2026-12-20T08:00:00Z'; lastNonInteractiveSignInDateTime = $null; lastSuccessfulSignInDateTime = $null }
        $use.LastUse | Should -BeNullOrEmpty
        $use.AttemptsOnly | Should -BeTrue
        $use.Text | Should -Be 'no successful sign-in since December 2023, attempts without success until 2026-12-20'
    }

    It 'keeps an attempt from before Microsoft recorded success' {
        $use = Get-AccountUse -SignInActivity @{ lastSignInDateTime = '2022-05-01T08:00:00Z'; lastSuccessfulSignInDateTime = $null }
        $use.LastUse.Year | Should -Be 2022
        $use.AttemptsOnly | Should -BeFalse
        $use.Text | Should -Be 'last sign-in 2022-05-01'
    }

    It 'falls back to the attempts when the property is not returned' {
        (Get-AccountUse -SignInActivity @{ lastSignInDateTime = '2026-05-01T08:00:00Z' }).Text | Should -Be 'last sign-in 2026-05-01'
        (Get-AccountUse -SignInActivity ([PSCustomObject]@{ LastSignInDateTime = [datetime]'2026-05-01T08:00:00Z' })).LastUse.Year | Should -Be 2026
    }

    It 'has no date for an account without any sign-in' -ForEach @(
        @{ Activity = $null }
        @{ Activity = @{ lastSignInDateTime = $null; lastNonInteractiveSignInDateTime = $null; lastSuccessfulSignInDateTime = $null } }
    ) {
        $use = Get-AccountUse -SignInActivity $Activity
        $use.LastUse | Should -BeNullOrEmpty
        $use.AttemptsOnly | Should -BeFalse
        $use.Text | Should -Be 'no sign-in recorded'
    }
}
