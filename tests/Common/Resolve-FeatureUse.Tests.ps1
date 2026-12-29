BeforeDiscovery {
    $row = { param($Id, $Status, $Value = '', $Setting = 'Setting') @{ Id = $Id; Status = $Status; Value = $Value; Setting = $Setting } }
    $script:cases = @(
        # Conditional Access
        @{ Feature = 'conditional-access'; Because = 'one policy is on'; Expected = 'In use'; Text = '1 of 3 policies are on.'
            Files = @{ '05-Conditional-Access.csv' = @(@{ State = 'enabled' }, @{ State = 'disabled' }, @{ State = 'enabledForReportingButNotEnforced' }) } }
        @{ Feature = 'conditional-access'; Because = 'policies only report'; Expected = 'Partly set up'
            Files = @{ '05-Conditional-Access.csv' = @(@{ State = 'disabled' }, @{ State = 'enabledForReportingButNotEnforced' }) } }
        @{ Feature = 'conditional-access'; Because = 'every policy is off'; Expected = 'Not in use'; Files = @{ '05-Conditional-Access.csv' = @(@{ State = 'disabled' }) } }
        @{ Feature = 'conditional-access'; Because = 'a complete read found none'; Expected = 'Not in use'; Files = @{ '05-Conditional-Access.csv' = @() } }
        @{ Feature = 'conditional-access'; Because = 'the read was partial'; Expected = 'Not verified'; Files = @{ '05-Conditional-Access.csv' = @() }; Partial = $true }
        @{ Feature = 'conditional-access'; Because = 'only the check ran'; Expected = 'In use'; Checks = @(& $row 'ENTRA-CA-003' 'Pass' '4') }
        @{ Feature = 'conditional-access'; Because = 'the check found policies, none on'; Expected = 'Partly set up'
            Checks = @((& $row 'ENTRA-CA-003' 'Warning' '0'), (& $row 'ENTRA-CA-002' 'Info' '2')) }
        @{ Feature = 'conditional-access'; Because = 'nothing was collected'; Expected = 'Not verified' }

        # MFA
        @{ Feature = 'mfa-enforcement'; Because = 'a policy covers everyone'; Expected = 'In use'; Checks = @(& $row 'CA-MFA-ALL-001' 'Pass') }
        @{ Feature = 'mfa-enforcement'; Because = 'security defaults are on'; Expected = 'In use'; Checks = @((& $row 'CA-MFA-ALL-001' 'Fail'), (& $row 'ENTRA-SECDEFAULT-001' 'Pass')) }
        @{ Feature = 'mfa-enforcement'; Because = 'a policy covers part of the tenant'; Expected = 'Partly set up'; Checks = @(& $row 'CA-MFA-ALL-001' 'Review') }
        @{ Feature = 'mfa-enforcement'; Because = 'only administrators are covered'; Expected = 'Partly set up'; Checks = @((& $row 'CA-MFA-ALL-001' 'Fail'), (& $row 'CA-MFA-ADMIN-001' 'Pass')) }
        @{ Feature = 'mfa-enforcement'; Because = 'people registered a method without a policy'; Expected = 'Partly set up'; Text = '2 of 3 accounts have registered an MFA method, but no policy requires MFA for all users.'
            Checks = @(& $row 'CA-MFA-ALL-001' 'Fail')
            Files = @{ '03-MFA-Report.csv' = @(@{ IsMfaRegistered = 'True'; MfaScope = 'Counted' }, @{ IsMfaRegistered = 'True'; MfaScope = 'Counted' }, @{ IsMfaRegistered = 'False'; MfaScope = 'Counted' }, @{ IsMfaRegistered = 'True'; MfaScope = 'Excluded' }) } }
        @{ Feature = 'mfa-enforcement'; Because = 'no policy and nobody registered'; Expected = 'Not in use'
            Checks = @(& $row 'CA-MFA-ALL-001' 'Fail'); Files = @{ '03-MFA-Report.csv' = @(@{ IsMfaRegistered = 'False' }); '05-Conditional-Access.csv' = @() } }
        @{ Feature = 'mfa-enforcement'; Because = 'nobody registered, but the policies were not read'; Expected = 'Not verified'
            Checks = @(& $row 'CA-MFA-ALL-001' 'Fail'); Files = @{ '03-MFA-Report.csv' = @(@{ IsMfaRegistered = 'False' }) } }
        @{ Feature = 'mfa-enforcement'; Because = 'policies ask some users for MFA'; Expected = 'Partly set up'; Text = '2 policies ask for MFA, but not every user and sign-in is covered.'
            Checks = @((& $row 'CA-MFA-ALL-001' 'Fail'), (& $row 'CA-MFA-ADMIN-001' 'Fail'))
            Files = @{ '03-MFA-Report.csv' = @(@{ IsMfaRegistered = 'True' }); '05-Conditional-Access.csv' = @(
                @{ State = 'enabled'; PolicyDetails = '{"controls":["mfa"],"strength":null}' }
                @{ State = 'enabled'; PolicyDetails = '{"controls":[],"strength":"Strength A"}' }
                @{ State = 'enabled'; PolicyDetails = '{"controls":["block"],"strength":null}' }
                @{ State = 'enabledForReportingButNotEnforced'; PolicyDetails = '{"controls":["mfa"],"strength":null}' }) } }
        @{ Feature = 'mfa-enforcement'; Because = 'registration was not collected'; Expected = 'Not verified'; Checks = @(& $row 'CA-MFA-ALL-001' 'Fail') }
        @{ Feature = 'mfa-enforcement'; Because = 'policies were not collected'; Expected = 'Not verified'; Checks = @(& $row 'CA-MFA-ALL-001' 'Unknown') }

        # Privileged Identity Management
        @{ Feature = 'privileged-identity-management'; Because = 'a role assignment is eligible'; Expected = 'In use'; Text = '1 role assignment is eligible.'
            Files = @{ '04-Admin-Roles.csv' = @(@{ AssignmentType = 'Eligible' }, @{ AssignmentType = 'Active' }) } }
        @{ Feature = 'privileged-identity-management'; Because = 'permanent Global Administrators remain'; Expected = 'Partly set up'
            Checks = @(& $row 'ENTRA-PIM-001' 'Fail'); Files = @{ '04-Admin-Roles.csv' = @(@{ AssignmentType = 'Eligible' }, @{ AssignmentType = 'Eligible' }) } }
        @{ Feature = 'privileged-identity-management'; Because = 'every assignment is active'; Expected = 'Not in use'; Files = @{ '04-Admin-Roles.csv' = @(@{ AssignmentType = 'Active' }) } }
        @{ Feature = 'privileged-identity-management'; Because = 'an older file has no assignment type'; Expected = 'Not verified'; Files = @{ '04-Admin-Roles.csv' = @(@{ RoleName = 'Role' }) } }

        # Identity Protection
        @{ Feature = 'identity-protection'; Because = 'both risks cover everyone'; Expected = 'In use'; Checks = @((& $row 'CA-SIGNINRISK-001' 'Pass'), (& $row 'CA-USERRISK-001' 'Pass')) }
        @{ Feature = 'identity-protection'; Because = 'one risk has no policy'; Expected = 'Partly set up'; Text = 'Sign-in risk covers everyone. User risk has no policy.'
            Checks = @((& $row 'CA-SIGNINRISK-001' 'Pass'), (& $row 'CA-USERRISK-001' 'Fail')) }
        @{ Feature = 'identity-protection'; Because = 'neither risk has a policy'; Expected = 'Not in use'; Checks = @((& $row 'CA-SIGNINRISK-001' 'Fail'), (& $row 'CA-USERRISK-001' 'Fail')) }
        @{ Feature = 'identity-protection'; Because = 'a risk policy only reports'; Expected = 'Partly set up'; Text = 'Sign-in risk has a policy in report-only mode. User risk has no policy.'
            Checks = @((& $row 'CA-SIGNINRISK-001' 'Fail'), (& $row 'CA-USERRISK-001' 'Fail'))
            Files = @{ '05-Conditional-Access.csv' = @(
                @{ State = 'enabledForReportingButNotEnforced'; PolicyDetails = '{"signInRisk":["high"],"userRisk":[]}' }
                @{ State = 'disabled'; PolicyDetails = '{"signInRisk":[],"userRisk":["high"]}' }) } }
        @{ Feature = 'identity-protection'; Because = 'report-only policies have no risk condition'; Expected = 'Not in use'
            Checks = @((& $row 'CA-SIGNINRISK-001' 'Fail'), (& $row 'CA-USERRISK-001' 'Fail'))
            Files = @{ '05-Conditional-Access.csv' = @(@{ State = 'enabledForReportingButNotEnforced'; PolicyDetails = '{"signInRisk":[],"userRisk":[]}' }) } }
        @{ Feature = 'identity-protection'; Because = 'one risk was not verified'; Expected = 'Not verified'; Checks = @(& $row 'CA-SIGNINRISK-001' 'Fail') }

        # Intune
        @{ Feature = 'device-management'; Because = 'devices and policies exist'; Expected = 'In use'; Text = '2 devices are enrolled and 1 compliance policy exists.'
            Files = @{ '13-Device-Summary.csv' = @(@{ Id = 1 }, @{ Id = 2 }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'no device has synced lately'; Expected = 'Partly set up'; Text = '2 devices are enrolled, but none synced in the last 30 days.'
            Files = @{ '13-Device-Summary.csv' = @(@{ LastSyncDateTime = "$((Get-Date).AddDays(-40))" }, @{ LastSyncDateTime = (Get-Date).AddDays(-200).ToString() }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'some devices still sync'; Expected = 'In use'; Text = '1 of 2 enrolled devices synced in the last 30 days and 1 compliance policy exists.'
            Files = @{ '13-Device-Summary.csv' = @(@{ LastSyncDateTime = (Get-Date).AddDays(-2).ToString() }, @{ LastSyncDateTime = (Get-Date).AddDays(-200).ToString() }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'a sync date is unreadable'; Expected = 'In use'; Text = '2 devices are enrolled and 1 compliance policy exists.'
            Files = @{ '13-Device-Summary.csv' = @(@{ LastSyncDateTime = 'x' }, @{ LastSyncDateTime = (Get-Date).AddDays(-200).ToString() }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'devices have no policy'; Expected = 'Partly set up'; Files = @{ '13-Device-Summary.csv' = @(@{ Id = 1 }); '14-Compliance-Policies.csv' = @() } }
        @{ Feature = 'device-management'; Because = 'a policy has no device'; Expected = 'Partly set up'; Files = @{ '13-Device-Summary.csv' = @(); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'no device is enrolled'; Expected = 'Not in use'; Files = @{ '13-Device-Summary.csv' = @(); '14-Compliance-Policies.csv' = @() } }
        @{ Feature = 'device-management'; Because = 'most devices are not compliant'; Expected = 'Partly set up'; Text = '3 devices are enrolled, but 2 of 3 are not compliant.'
            Files = @{ '13-Device-Summary.csv' = @(@{ ComplianceState = 'noncompliant' }, @{ ComplianceState = 'noncompliant' }, @{ ComplianceState = 'compliant' }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'no device is compliant'; Expected = 'Partly set up'; Text = '2 devices are enrolled, but none of them is compliant.'
            Files = @{ '13-Device-Summary.csv' = @(@{ ComplianceState = 'noncompliant' }, @{ ComplianceState = 'noncompliant' }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'half of the devices are compliant'; Expected = 'In use'; Text = '2 devices are enrolled and 1 compliance policy exists.'
            Files = @{ '13-Device-Summary.csv' = @(@{ ComplianceState = 'noncompliant' }, @{ ComplianceState = 'compliant' }); '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }
        @{ Feature = 'device-management'; Because = 'Defender sees more devices'; Expected = 'In use'; Text = '2 devices are enrolled and 1 compliance policy exists. Defender for Endpoint sees at least 40 devices, more than Intune manages.'
            Files = @{ '13-Device-Summary.csv' = @(@{ Id = 1 }, @{ Id = 2 }); '14-Compliance-Policies.csv' = @(@{ Id = 1 })
                '17-Improvement-Actions.csv' = @(@{ ActionName = 'scid_2010'; ImplementationStatus = '3/40 exposed device(s)' }, @{ ActionName = 'scid_96'; ImplementationStatus = '1/12 exposed device(s)' }) } }
        @{ Feature = 'device-management'; Because = 'devices were not collected'; Expected = 'Not verified'; Files = @{ '14-Compliance-Policies.csv' = @(@{ Id = 1 }) } }

        # Defender for Office 365
        @{ Feature = 'defender-safe-links'; Because = 'a preset manages it'; Expected = 'In use'; Text = 'The Standard preset security policy is on. Who it covers was not checked.'
            Checks = @(& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'Managed by Standard preset security policy' 'Safe Links Policy (Standard Preset Security Policy123)') }
        @{ Feature = 'defender-safe-links'; Because = 'a custom policy applies, even with weak settings'; Expected = 'In use'
            Checks = @(& $row 'DEFENDER-SAFELINKS-001' 'Fail' 'False' 'Real-time URL Scanning (Policy A)') }
        @{ Feature = 'defender-safe-links'; Because = 'a custom policy covers whole domains'; Expected = 'In use'; Text = 'A custom policy applies to whole domains.'
            Checks = @((& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Policy A; applies to 1 user(s))'), (& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Policy B; applies to 2 domain(s))')) }
        @{ Feature = 'defender-safe-links'; Because = 'a custom policy covers groups'; Expected = 'In use'; Text = 'A custom policy applies to chosen groups. Who is in them was not checked.'
            Checks = @(& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Policy A; applies to 1 group(s), 2 domain(s))') }
        @{ Feature = 'defender-safe-links'; Because = 'the user condition narrows the domains'; Expected = 'Partly set up'
            Text = "A custom policy applies, but only to users chosen by name. Everyone else has only Microsoft's built-in protection."
            Checks = @((& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Policy A; applies to 1 user(s), 6 domain(s))'), (& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Built-In Protection Policy)')) }
        @{ Feature = 'defender-safe-links'; Because = 'only built-in protection applies'; Expected = 'Partly set up'
            Checks = @(& $row 'DEFENDER-SAFELINKS-001' 'Pass' 'True' 'Real-time URL Scanning (Built-In Protection Policy)') }
        @{ Feature = 'defender-safe-links'; Because = 'the tenant has no policy'; Expected = 'Not in use'; Checks = @(& $row 'DEFENDER-SAFELINKS-001' 'Fail' 'None configured' 'Safe Links Policies') }
        @{ Feature = 'defender-safe-attachments'; Because = 'the only policy is off'; Expected = 'Not in use'
            Checks = @(& $row 'DEFENDER-SAFEATTACH-001' 'Fail' 'False' 'Policy Enabled (Policy A)') }
        @{ Feature = 'defender-safe-attachments'; Because = 'the assignment could not be read'; Expected = 'Not verified'
            Checks = @(& $row 'DEFENDER-SAFEATTACH-001' 'Pass' 'True' 'Policy Enabled (Policy A; assignment not verified)') }
        @{ Feature = 'defender-safe-attachments'; Because = 'policies were not collected'; Expected = 'Not verified' }
        @{ Feature = 'defender-antiphishing'; Because = 'one policy has all impersonation settings'; Expected = 'In use'
            Checks = @('Mailbox Intelligence Protection', 'Targeted User Protection', 'Targeted Domain Protection' | ForEach-Object { & $row 'DEFENDER-ANTIPHISH-001' 'Pass' 'True' "$_ (Policy A)" }) }
        @{ Feature = 'defender-antiphishing'; Because = 'the policy names a few users'; Expected = 'Partly set up'; Text = 'A policy protects users, domains and mailboxes against impersonation, but only for users chosen by name.'
            Checks = @('Mailbox Intelligence Protection', 'Targeted User Protection', 'Targeted Domain Protection' | ForEach-Object { & $row 'DEFENDER-ANTIPHISH-001' 'Pass' 'True' "$_ (Policy A; applies to 3 user(s))" }) }
        @{ Feature = 'defender-antiphishing'; Because = 'the assignment could not be read'; Expected = 'Not verified'
            Checks = @('Mailbox Intelligence Protection', 'Targeted User Protection', 'Targeted Domain Protection' | ForEach-Object { & $row 'DEFENDER-ANTIPHISH-001' 'Pass' 'True' "$_ (Policy A; assignment not verified)" }) }
        @{ Feature = 'defender-antiphishing'; Because = 'settings are split over two policies'; Expected = 'Partly set up'
            Checks = @((& $row 'DEFENDER-ANTIPHISH-001' 'Pass' 'True' 'Targeted User Protection (Policy A)'), (& $row 'DEFENDER-ANTIPHISH-001' 'Pass' 'True' 'Targeted Domain Protection (Policy B)')) }
        @{ Feature = 'defender-antiphishing'; Because = 'only the free default policy exists'; Expected = 'Not in use'
            Checks = @((& $row 'DEFENDER-ANTIPHISH-001' 'Fail' 'False' 'Targeted User Protection (Office365 AntiPhish Default (Default))'), (& $row 'DEFENDER-ANTIPHISH-001' 'Pass' '2' 'Phishing Threshold (Office365 AntiPhish Default (Default))')) }

        # Defender for Endpoint
        @{ Feature = 'defender-endpoint'; Because = 'Secure Score lists devices'; Expected = 'In use'; Text = 'At least 12 devices report to Defender for Endpoint.'
            Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'scid_1'; ImplementationStatus = '3/12 exposed devices' }, @{ ActionName = 'scid_2'; ImplementationStatus = '5/9 exposed devices' }) } }
        @{ Feature = 'defender-endpoint'; Because = 'a passing Secure Score check is not a device'; Expected = 'Not verified'
            Checks = @((& $row 'DEFENDER-VULNSCAN-001' 'Pass'), (& $row 'DEFENDER-REALTIMESCAN-001' 'Pass')); Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'MFARegistrationV2' }) } }
        @{ Feature = 'defender-cloud-apps'; Because = 'the check is always manual'; Expected = 'Not verified'; Checks = @(& $row 'DEFENDER-CLOUDAPPS-001' 'Review') }
        @{ Feature = 'defender-cloud-apps'; Because = 'Secure Score shows only that it is on'; Expected = 'Not verified'; Text = 'The service is on, but Microsoft Graph does not show whether apps are connected. Check Settings > Cloud apps > App connectors in the Defender portal.'
            Checks = @(& $row 'DEFENDER-CLOUDAPPS-001' 'Review'); Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'mcas_mda_enabled'; ImplementationStatus = 'Defender for Cloud Apps is: true' }) } }
        @{ Feature = 'defender-cloud-apps'; Because = 'Secure Score shows that it is off'; Expected = 'Not in use'
            Checks = @(& $row 'DEFENDER-CLOUDAPPS-001' 'Review'); Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'mcas_mda_enabled'; ImplementationStatus = 'Defender for Cloud Apps is: false' }) } }
        @{ Feature = 'defender-priority-accounts'; Because = 'the Strict preset is off and tags are unknown'; Expected = 'Not verified'; Checks = @(& $row 'DEFENDER-PRIORITY-002' 'Fail') }
        @{ Feature = 'defender-priority-accounts'; Because = 'the Strict preset is on'; Expected = 'In use'; Checks = @(& $row 'DEFENDER-PRIORITY-002' 'Pass') }

        # Purview
        @{ Feature = 'dlp-policies'; Because = 'a policy is enforced'; Expected = 'In use'; Text = 'DLP policies: 1 of 2 enforcing, 1 in simulation.'; Checks = @(& $row 'COMPLIANCE-DLP-001' 'Pass' '1 of 2 enforcing, 1 in simulation') }
        @{ Feature = 'dlp-policies'; Because = 'policies only simulate'; Expected = 'Partly set up'; Checks = @(& $row 'COMPLIANCE-DLP-001' 'Fail' '0 of 1 enforcing, 1 in simulation') }
        @{ Feature = 'dlp-policies'; Because = 'the tenant has none'; Expected = 'Not in use'; Checks = @(& $row 'COMPLIANCE-DLP-001' 'Fail' '0') }
        @{ Feature = 'data-retention'; Because = 'the workload was not read'; Expected = 'Not verified'; Checks = @(& $row 'PURVIEW-RETENTION-001' 'Unknown') }
        @{ Feature = 'sensitivity-labels'; Because = 'labels are published'; Expected = 'In use'; Checks = @(& $row 'COMPLIANCE-LABELS-001' 'Pass') }
        @{ Feature = 'sensitivity-labels'; Because = 'no label is published'; Expected = 'Not in use'; Checks = @(& $row 'COMPLIANCE-LABELS-001' 'Fail') }
        @{ Feature = 'customer-lockbox'; Because = 'it is on'; Expected = 'In use'; Checks = @(& $row 'EXO-LOCKBOX-001' 'Pass' 'True') }
        @{ Feature = 'customer-lockbox'; Because = 'it is off and the check says Review'; Expected = 'Not in use'; Checks = @(& $row 'EXO-LOCKBOX-001' 'Review' 'False') }

        # Switches and policies that only Get-FeatureSetting.ps1 reads (#1399)
        @{ Feature = 'safe-documents'; Because = 'the switch is on'; Expected = 'In use'; Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'safe-documents'; State = 'On'; DataStatus = 'Read' }) } }
        @{ Feature = 'safe-documents'; Because = 'the switch is off'; Expected = 'Not in use'; Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'safe-documents'; State = 'Off'; DataStatus = 'Read' }) } }
        @{ Feature = 'safe-documents'; Because = 'the cmdlet is missing'; Expected = 'Not verified'; Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'safe-documents'; State = ''; DataStatus = 'Not read' }) } }
        @{ Feature = 'privileged-access-management'; Because = 'tasks have an approval policy'; Expected = 'In use'; Text = '5 approval policies cover privileged tasks in Exchange Online.'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'privileged-access-management'; Signal = 'Approval for privileged tasks'; State = 'On'; Count = '5'; DataStatus = 'Read' }, @{ FeatureId = 'privileged-access-management'; Signal = 'Default approvers'; State = 'On'; DataStatus = 'Read' }) } }
        @{ Feature = 'privileged-access-management'; Because = 'approvers are chosen and no task has a policy'; Expected = 'Partly set up'; Text = 'Approvers are chosen, but no task has an approval policy, so nothing needs approval yet.'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'privileged-access-management'; Signal = 'Approval for privileged tasks'; State = 'On'; Count = '0'; DataStatus = 'Read' }, @{ FeatureId = 'privileged-access-management'; Signal = 'Default approvers'; State = 'On'; DataStatus = 'Read' }) } }
        @{ Feature = 'privileged-access-management'; Because = 'the switch is on without approvers or policies'; Expected = 'Not in use'; Text = 'No approvers are chosen and no task has an approval policy, so nothing needs approval.'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'privileged-access-management'; Signal = 'Approval for privileged tasks'; State = 'On'; Count = '0'; DataStatus = 'Read' }, @{ FeatureId = 'privileged-access-management'; Signal = 'Default approvers'; State = 'Off'; DataStatus = 'Read' }) } }
        @{ Feature = 'privileged-access-management'; Because = 'it is off'; Expected = 'Not in use'; Text = 'No approval is needed for privileged tasks.'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'privileged-access-management'; Signal = 'Approval for privileged tasks'; State = 'Off'; Count = ''; DataStatus = 'Read' }, @{ FeatureId = 'privileged-access-management'; Signal = 'Default approvers'; State = 'On'; DataStatus = 'Read' }) } }
        @{ Feature = 'privileged-access-management'; Because = 'the number of policies is missing'; Expected = 'Not verified'; Text = 'Approval is switched on, but this run could not read for which tasks. Look in the Microsoft 365 admin center > Settings > Org settings > Security & privacy > Privileged access.'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'privileged-access-management'; Signal = 'Approval for privileged tasks'; State = 'On'; Count = ''; DataStatus = 'Read' }, @{ FeatureId = 'privileged-access-management'; Signal = 'Default approvers'; State = 'On'; DataStatus = 'Read' }) } }
        @{ Feature = 'remote-help'; Because = 'it is off'; Expected = 'Not in use'; Files = @{ '15p-Feature-Settings.csv' = @(@{ FeatureId = 'remote-help'; State = 'Off'; DataStatus = 'Read' }) } }
        @{ Feature = 'endpoint-privilege-management'; Because = 'a policy is assigned'; Expected = 'In use'; Text = '1 of 2 policies are assigned.'
            Files = @{ '15p-Feature-Settings.csv' = @(@{ FeatureId = 'endpoint-privilege-management'; Count = '1'; Total = '2'; DataStatus = 'Read' }) } }
        @{ Feature = 'endpoint-privilege-management'; Because = 'no policy is assigned'; Expected = 'Partly set up'
            Files = @{ '15p-Feature-Settings.csv' = @(@{ FeatureId = 'endpoint-privilege-management'; Count = '0'; Total = '2'; DataStatus = 'Read' }) } }
        @{ Feature = 'endpoint-privilege-management'; Because = 'there is no policy'; Expected = 'Not in use'
            Files = @{ '15p-Feature-Settings.csv' = @(@{ FeatureId = 'endpoint-privilege-management'; Count = '0'; Total = '0'; DataStatus = 'Read' }) } }
        @{ Feature = 'customer-key'; Because = 'one of two reads found a policy'; Expected = 'In use'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'customer-key'; Count = '1'; DataStatus = 'Read' }, @{ FeatureId = 'customer-key'; Count = ''; DataStatus = 'Not read' }) } }
        @{ Feature = 'customer-key'; Because = 'neither read found a policy'; Expected = 'Not in use'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'customer-key'; Count = '0'; DataStatus = 'Read' }, @{ FeatureId = 'customer-key'; Count = '0'; DataStatus = 'Read' }) } }
        @{ Feature = 'customer-key'; Because = 'one read failed and the other found none'; Expected = 'Not verified'
            Files = @{ '18c-Feature-Settings.csv' = @(@{ FeatureId = 'customer-key'; Count = '0'; DataStatus = 'Read' }, @{ FeatureId = 'customer-key'; Count = ''; DataStatus = 'Not read' }) } }
        @{ Feature = 'records-management'; Because = 'a label declares records'; Expected = 'In use'
            Files = @{ '19d-Feature-Settings.csv' = @(@{ FeatureId = 'records-management'; Count = '1'; Total = '4'; DataStatus = 'Read' }) } }
        @{ Feature = 'records-management'; Because = 'no label declares records'; Expected = 'Not in use'; Text = 'None of 4 retention labels declares records.'
            Files = @{ '19d-Feature-Settings.csv' = @(@{ FeatureId = 'records-management'; Count = '0'; Total = '4'; DataStatus = 'Read' }) } }
        @{ Feature = 'audit-premium'; Because = 'the tenant has its own policy'; Expected = 'In use'; Text = '1 audit retention policy of your own is on.'
            Files = @{ '19d-Feature-Settings.csv' = @(@{ FeatureId = 'audit-premium'; Count = '1'; Total = '1'; DataStatus = 'Read' }) } }
        @{ Feature = 'audit-premium'; Because = 'only the default policy applies'; Expected = 'Partly set up'
            Files = @{ '19d-Feature-Settings.csv' = @(@{ FeatureId = 'audit-premium'; Count = '0'; Total = '0'; DataStatus = 'Read' }) } }

        # Defender for Identity
        @{ Feature = 'defender-identity'; Because = 'sensors report to Secure Score'; Expected = 'In use'; Text = 'Secure Score has 2 items about Active Directory that sensors report.'
            Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'AATP_AccountWithLeakedCredentials' }, @{ ActionName = 'AATP_A' }, @{ ActionName = 'AATP_B' }) } }
        @{ Feature = 'defender-identity'; Because = 'the only item needs no sensor'; Expected = 'Not verified'
            Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'AATP_AccountWithLeakedCredentials'; CurrentScore = '5'; MaxScore = '5' }, @{ ActionName = 'scid_1' }) } }
        @{ Feature = 'defender-identity'; Because = 'Secure Score asks for the first sensor'; Expected = 'Not in use'
            Files = @{ '17-Improvement-Actions.csv' = @(@{ ActionName = 'AATP_Start'; Title = 'Start your Defender for Identity deployment, installing Sensors on Domain Controllers'; CurrentScore = '0'; MaxScore = '5' }) } }

        # Endpoint DLP
        @{ Feature = 'endpoint-dlp'; Because = 'a policy covers devices'; Expected = 'In use'; Text = '1 DLP policy covers devices.'
            Files = @{ '19-DLP-Policies.csv' = @(@{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=Enable; Locations=Exchange, Endpoints' }, @{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=TestWithNotifications; Locations=Endpoints' }) } }
        @{ Feature = 'endpoint-dlp'; Because = 'the policy only simulates'; Expected = 'Partly set up'
            Files = @{ '19-DLP-Policies.csv' = @(@{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=TestWithoutNotifications; Locations=Endpoints' }) } }
        @{ Feature = 'endpoint-dlp'; Because = 'the policy for devices is off'; Expected = 'Not in use'; Text = 'A DLP policy for devices exists, but none is on.'
            Files = @{ '19-DLP-Policies.csv' = @(@{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=Disable; Locations=Endpoints' }) } }
        @{ Feature = 'endpoint-dlp'; Because = 'policies cover other places only'; Expected = 'Not in use'; Text = 'No DLP policy covers devices.'
            Files = @{ '19-DLP-Policies.csv' = @(@{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=Enable; Locations=Exchange' }, @{ ItemType = 'DlpRule'; Enabled = 'True'; Details = 'Policy=Endpoints' }) } }
        @{ Feature = 'endpoint-dlp'; Because = 'the locations of a policy are unclear'; Expected = 'Not verified'
            Files = @{ '19-DLP-Policies.csv' = @(@{ ItemType = 'DlpPolicy'; Enabled = 'True'; Details = 'Mode=Enable; Locations=No recognized locations returned' }) } }
        @{ Feature = 'endpoint-dlp'; Because = 'the read was partial'; Expected = 'Not verified'; Files = @{ '19-DLP-Policies.csv' = @() }; Partial = $true }

        # Communication Compliance
        @{ Feature = 'communication-compliance'; Because = 'a policy is on'; Expected = 'In use'; Checks = @(& $row 'COMPLIANCE-COMMS-001' 'Pass' '1 enabled policy') }
        @{ Feature = 'communication-compliance'; Because = 'there is no policy'; Expected = 'Not in use'; Checks = @(& $row 'COMPLIANCE-COMMS-001' 'Warning' 'None configured') }
        @{ Feature = 'communication-compliance'; Because = 'every policy is off'; Expected = 'Not in use'; Text = 'Policies exist, but none is on.'; Checks = @(& $row 'COMPLIANCE-COMMS-001' 'Warning' '2 policies (none enabled)') }
        @{ Feature = 'communication-compliance'; Because = 'the account may not read them'; Expected = 'Not verified'; Checks = @(& $row 'COMPLIANCE-COMMS-001' 'Unknown' 'Not collected') }

        # Microsoft 365 Copilot
        @{ Feature = 'microsoft-365-copilot'; Because = 'most people with a license use it'; Expected = 'In use'; Text = '30 of 40 users with a license used Copilot in the last 28 days.'
            Files = @{ '44-Service-Usage.csv' = @(@{ Area = 'Microsoft 365'; Service = 'All services'; UserCount = '90'; ActiveUsers = '1' }, @{ Area = 'Microsoft 365 Copilot'; Service = 'Any app'; UserCount = '40'; ActiveUsers = '30'; PeriodDays = '28' }) } }
        @{ Feature = 'microsoft-365-copilot'; Because = 'few people with a license use it'; Expected = 'Partly set up'
            Files = @{ '44-Service-Usage.csv' = @(@{ Area = 'Microsoft 365 Copilot'; Service = 'Any app'; UserCount = '40'; ActiveUsers = '3'; PeriodDays = '28' }) } }
        @{ Feature = 'microsoft-365-copilot'; Because = 'nobody uses it'; Expected = 'Not in use'; Text = 'None of 40 users with a license used Copilot in the last 28 days.'
            Files = @{ '44-Service-Usage.csv' = @(@{ Area = 'Microsoft 365 Copilot'; Service = 'Any app'; UserCount = '40'; ActiveUsers = '0'; PeriodDays = '28' }) } }
        @{ Feature = 'microsoft-365-copilot'; Because = 'nobody has a license'; Expected = 'Not in use'; Text = 'No user has a Copilot license assigned.'
            Files = @{ '44-Service-Usage.csv' = @(@{ Area = 'Microsoft 365 Copilot'; Service = 'Any app'; UserCount = '0'; ActiveUsers = '0'; PeriodDays = '28' }) } }
        @{ Feature = 'microsoft-365-copilot'; Because = 'the cloud has no usage report'; Expected = 'Not verified'
            Files = @{ '44-Service-Usage.csv' = @(@{ Area = 'Microsoft 365'; Service = 'All services'; UserCount = ''; ActiveUsers = ''; DataStatus = 'Not available in this cloud' }) } }
    )
}

BeforeAll {
    $moduleRoot = "$PSScriptRoot/../../src/M365-Assess"
    . "$moduleRoot/Common/Resolve-FeatureUse.ps1"
    $script:map = Get-Content "$moduleRoot/controls/sku-feature-map.json" -Raw | ConvertFrom-Json

    function Get-TestUse {
        param([string]$FeatureId, [object[]]$CheckRows = @(), [hashtable]$Files = @{}, [switch]$Partial)
        $checks = @{}
        foreach ($item in $CheckRows) {
            if (-not $checks.ContainsKey($item.Id)) { $checks[$item.Id] = [System.Collections.Generic.List[object]]::new() }
            $checks[$item.Id].Add([PSCustomObject]@{ CheckId = "$($item.Id).1"; Status = $item.Status; CurrentValue = $item.Value; Setting = $item.Setting })
        }
        $tables = @{}
        foreach ($name in $Files.Keys) { $tables[$name] = [PSCustomObject]@{ Rows = @($Files[$name] | ForEach-Object { [PSCustomObject]$_ }); Complete = -not $Partial } }
        Get-FeatureUse -FeatureId $FeatureId -Feature $script:map.featureGroups.$FeatureId -Checks $checks -Tables $tables
    }
}

Describe 'Get-FeatureUse' {
    It '<Feature> is <Expected> when <Because>' -ForEach $script:cases {
        $use = Get-TestUse -FeatureId $Feature -CheckRows @($Checks | Where-Object { $_ }) -Files $(if ($Files) { $Files } else { @{} }) -Partial:([bool]$Partial)
        $use.Result | Should -Be $Expected
        $use.Evidence | Should -Not -BeNullOrEmpty
        if ($Text) { $use.Evidence | Should -BeExactly $Text }
    }

    It 'has a rule or a presence check for every feature, and says so when nothing was collected' {
        foreach ($entry in $script:map.featureGroups.PSObject.Properties | Where-Object { $_.Value.kind -eq 'feature' }) {
            $use = Get-TestUse -FeatureId $entry.Name
            $use.Result | Should -Be 'Not verified' -Because $entry.Name
            $use.Evidence | Should -Not -BeNullOrEmpty -Because $entry.Name
        }
    }

    It 'never repeats a policy name in the evidence' {
        foreach ($id in 'DEFENDER-SAFELINKS-001', 'DEFENDER-SAFEATTACH-001', 'DEFENDER-ANTIPHISH-001') {
            $feature = @{ 'DEFENDER-SAFELINKS-001' = 'defender-safe-links'; 'DEFENDER-SAFEATTACH-001' = 'defender-safe-attachments'; 'DEFENDER-ANTIPHISH-001' = 'defender-antiphishing' }[$id]
            $use = Get-TestUse -FeatureId $feature -CheckRows @{ Id = $id; Status = 'Pass'; Value = 'True'; Setting = 'Targeted User Protection (Fabrikam finance)' }
            $use.Evidence | Should -Not -Match 'Fabrikam'
        }
    }
}
