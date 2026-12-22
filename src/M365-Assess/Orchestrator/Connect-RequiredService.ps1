function Write-WorkloadCommandWarning {
    [CmdletBinding()]
    param(
        [ValidateSet('ExchangeOnline', 'Purview')]
        [string]$Service,
        [string[]]$ActiveSections,
        [System.Collections.IList]$IssueList,
        [System.Collections.IDictionary]$WorkloadAccess,
        [string]$ExpectedTenantId,
        [string]$ExpectedAppId
    )

    # A successful sign-in can still leave the session without the commands
    # used by the collectors. Check the selected sections sharing this session
    # before the first one runs. Do not auto-load modules or call the service.
    if ($Service -eq 'ExchangeOnline') {
        $workload = 'Exchange Online'
        $checks = @(
            @{ Section = 'Email';      Label = 'Email';               Commands = @('Get-OrganizationConfig', 'Get-EXOMailbox', 'Get-TransportRule') }
            @{ Section = 'Inventory';  Label = 'Inventory';           Commands = @('Get-OrganizationConfig', 'Get-EXOMailbox', 'Get-DistributionGroup') }
            @{ Section = 'Security';   Label = 'Security (Defender)'; Commands = @('Get-OrganizationConfig', 'Get-AntiPhishPolicy', 'Get-SafeLinksPolicy', 'Get-SafeAttachmentPolicy') }
            @{ Section = 'Compromise'; Label = 'Compromise';          Commands = @('Get-EXOMailbox', 'Get-InboxRule', 'Get-TransportRule', 'Search-UnifiedAuditLog') }
        )
    }
    else {
        $workload = 'Purview'
        $shared = @('Get-DlpCompliancePolicy', 'Get-LabelPolicy', 'Get-RetentionCompliancePolicy')
        $checks = @(
            @{ Section = 'Security'; Label = 'Security (DLP, labels and retention)'; Commands = $shared + @(
                'Get-DlpComplianceRule', 'Get-Label', 'Get-AutoSensitivityLabelPolicy',
                'Get-ProtectionAlert', 'Get-SupervisoryReviewPolicyV2'
            ) }
            @{ Section = 'SOC2';     Label = 'SOC2 (confidentiality)';                Commands = $shared }
        )
    }

    $selected = @($checks | Where-Object { $_.Section -in $ActiveSections })
    if (!$selected.Count) { return }
    $record = [ordered]@{
        status = 'Unverified'
        sections = @($selected.Section)
        missing = @()
        bySection = [ordered]@{}
    }
    foreach ($check in $selected) { $record.bySection[$check.Section] = @() }
    if ($null -ne $WorkloadAccess) { $WorkloadAccess[$Service] = $record }

    try {
        # Get-ConnectionInformation describes the local REST sessions. Commands
        # from another tenant, a previous sign-in or a local function don't
        # establish what this connection imported.
        if (-not $ExpectedTenantId) { $ExpectedTenantId = (Get-MgContext -ErrorAction Stop).TenantId }
        if (-not $ExpectedTenantId) { throw 'The Graph tenant could not be identified.' }
        $connections = @(Get-ConnectionInformation -ErrorAction Stop | Where-Object {
            $_.State -eq 'Connected' -and $_.IsEopSession -eq ($Service -eq 'Purview')
        })
        if ($connections.Count -ne 1) { throw "Expected one active $workload connection. Found $($connections.Count)." }
        $connection = $connections[0]
        if ($connection.TenantID -ne $ExpectedTenantId) { throw 'The session tenant does not match the Graph tenant.' }
        if ($ExpectedAppId -and $connection.AppId -ne $ExpectedAppId) { throw 'The session application does not match the assessment app.' }
        if ($connection.ModulePrefix) { throw 'This session uses a command prefix. The collectors require unprefixed commands.' }
        if (-not $connection.ModuleName) { throw 'The connection has no session module.' }

        # ModuleName can be the generated module's directory or its file.
        $path = $connection.ModuleName.Replace('\', '/').TrimEnd('/')
        $name = ($path -split '/')[-1] -replace '\.(psm1|psd1)$', ''
        $modules = @(Get-Module -Name $name -ErrorAction Stop)
        if ($modules.Count -ne 1) { throw 'The session module could not be uniquely identified.' }
        $session = $modules[0]
        if ($path.Contains('/') -and $path -notin @($session.Path.Replace('\', '/'), $session.ModuleBase.Replace('\', '/'))) {
            throw 'The loaded module does not match the session module path.'
        }
        $available = @($session.ExportedFunctions.Keys) + @($session.ExportedCmdlets.Keys)
        if ($selected.Commands -contains 'Get-EXOMailbox') {
            # Get-EXOMailbox is a native EXO cmdlet, not a session proxy.
            if ($connection.ConnectionUsedForInbuiltCmdlets -ne $true) {
                throw 'The connection for native Exchange commands could not be confirmed.'
            }
            $native = @(Get-Module -Name ExchangeOnlineManagement -ErrorAction Stop)
            if ($native.Count -ne 1) { throw 'The native Exchange module could not be uniquely identified.' }
            $available = @($available | Where-Object { $_ -ne 'Get-EXOMailbox' })
            if ($native[0].ExportedCmdlets.ContainsKey('Get-EXOMailbox')) { $available += 'Get-EXOMailbox' }
        }

        $affected = foreach ($check in $selected) {
            $record.bySection[$check.Section] = @($check.Commands | Where-Object { $_ -notin $available })
            if ($record.bySection[$check.Section].Count) { $check.Label }
        }
        $record.missing = @($record.bySection.Values | ForEach-Object { $_ } | Sort-Object -Unique)
        if (-not $record.missing.Count) {
            $record.status = 'Available'
            return
        }
        $record.status = 'Missing'
        $message = "$workload connected without $($record.missing -join ', '). $($affected -join ', ') may be incomplete. " +
            "Check $workload roles (RBAC) for the connected identity and feature licensing, then reconnect. Graph consent is separate."
        $action = 'Review workload roles and licensing, then reconnect.'
    }
    catch {
        $message = "$workload connected, but command availability could not be verified. $($_.Exception.Message)"
        $action = 'Reconnect in a fresh PowerShell session and verify the selected tenant and account.'
    }
    Write-Host "    $([char]0x26A0) $message" -ForegroundColor Yellow
    Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
    if ($null -ne $IssueList -and -not ($IssueList | Where-Object { $_.ErrorMessage -eq $message })) {
        [void]$IssueList.Add([PSCustomObject]@{
            Severity = 'WARNING'; Section = 'Setup'; Collector = "$workload preflight"
            Description = 'Check command availability'
            ErrorMessage = $message; Action = $action
        })
    }
}

function Disconnect-LeftoverExchangeSession {
    # An interrupted run leaves its Exchange or Purview session open in the window.
    # With two sessions open, checks that must identify the session cannot run, and
    # commands may answer for another tenant. The run closes every session when it
    # finishes, so close leftovers before opening its own.
    [CmdletBinding()]
    param([string]$SectionName)

    # Do not load the module here: Connect-Service selects the version.
    if (-not (Get-Module -Name ExchangeOnlineManagement)) { return }
    try {
        $leftover = @(Get-ConnectionInformation -ErrorAction Stop)
        if (-not $leftover.Count) { return }
        Write-AssessmentLog -Level INFO -Message "Closing $($leftover.Count) Exchange or Purview session(s) left open in this PowerShell window" -Section $SectionName
        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction Stop | Out-Null
    }
    catch {
        Write-AssessmentLog -Level WARN -Message "Could not close earlier Exchange or Purview sessions: $($_.Exception.Message)" -Section $SectionName
    }
}

function Save-ExchangeAuditEvidence {
    # Reads the audit setting from the open Exchange session into the run's
    # $assessmentEvidence. Purview reports a different, unreliable value.
    [CmdletBinding()]
    param([string]$SectionName)

    try {
        . (Join-Path -Path $projectRoot -ChildPath 'Common/Get-ExoAuditConfig.ps1')
        $assessmentEvidence.ExchangeAudit = Get-ExoAuditConfig -ExpectedTenantId $script:resolvedTenantId
    }
    catch {
        $assessmentEvidence.ExchangeAudit = [PSCustomObject]@{ Error = $_.Exception.Message }
        Write-AssessmentLog -Level WARN -Message "Could not capture Exchange audit evidence: $($_.Exception.Message)" -Section $SectionName
    }
}

function Connect-RequiredService {
    [CmdletBinding()]
    param(
        [string[]]$Services,
        [string]$SectionName
    )

    # EXO-first can bind incompatible identity assemblies before Graph authenticates.
    if (@($Services | Where-Object { $_ -in @('ExchangeOnline', 'Purview', 'Teams') -and -not $failedServices.Contains($_) }).Count -gt 0) {
        $Services = @('Graph') + @($Services | Where-Object { $_ -ne 'Graph' })
    }
    foreach ($svc in $Services) {
        if ($connectedServices.Contains($svc)) { continue }
        if ($failedServices.Contains($svc)) { continue }

        # Friendly display names for host output
        $serviceDisplayName = switch ($svc) {
            'Graph'          { 'Microsoft Graph' }
            'ExchangeOnline' { 'Exchange Online' }
            'Purview'        { 'Purview (Security & Compliance)' }
            'PowerBI'        { 'Power BI' }
            'Teams'          { 'Microsoft Teams' }
            default          { $svc }
        }

        # MicrosoftTeams is optional: without it the Teams collector reports the
        # checks it reads as not evaluated, so a missing module is not an error.
        if ($svc -eq 'Teams' -and -not (Get-Module -Name MicrosoftTeams -ListAvailable -ErrorAction SilentlyContinue)) {
            $failedServices.Add($svc) | Out-Null
            if ($null -ne $serviceSignIns) { $serviceSignIns[$svc] = 'NotInstalled' }
            Write-AssessmentLog -Level WARN -Message 'MicrosoftTeams module not installed: Teams external access, meeting and messaging checks will be reported as not evaluated. Install-Module MicrosoftTeams -Scope CurrentUser' -Section $SectionName
            continue
        }
        # No sign-in prompt for a workload the tenant isn't licensed for: the Teams
        # collector already reports its checks as NotLicensed from the same plans.
        if ($svc -eq 'Teams' -and $script:tenantLicenses -and $script:tenantLicenses.ActiveServicePlans.Count -gt 0) {
            $teamsPlans = @('TEAMS1', 'TEAMS_GOV', 'TEAMS_AR_GCCHIGH', 'TEAMS_AR_DOD')
            if (-not @($teamsPlans | Where-Object { $script:tenantLicenses.ActiveServicePlans.Contains($_) }).Count) {
                $failedServices.Add($svc) | Out-Null
                if ($null -ne $serviceSignIns) { $serviceSignIns[$svc] = 'NotLicensed' }
                Write-AssessmentLog -Level INFO -Message 'No Teams service plan is active in this tenant: skipping the Microsoft Teams sign-in (Teams checks are reported as not licensed).' -Section $SectionName
                continue
            }
        }
        if (-not $script:Milestones) { Write-Host "    Connecting to $serviceDisplayName..." -ForegroundColor Yellow }
        if (-not $PreflightOnly -and (Get-Command -Name Update-ProgressStatus -ErrorAction SilentlyContinue)) {
            Update-ProgressStatus -Message "Connecting to $serviceDisplayName..."
        }

        Write-AssessmentLog -Level INFO -Message "Connecting to $svc..." -Section $SectionName
        try {
            if ($svc -in @('ExchangeOnline', 'Purview', 'Teams') -and -not $connectedServices.Contains('Graph')) {
                throw "Graph authentication failed; $svc cannot safely load. Start a fresh session and resolve Graph authentication."
            }
            if ($svc -eq 'Purview' -and $ManagedIdentity -and ($PreflightOnly -or $NonInteractive)) {
                throw 'Purview cannot use managed identity. Use a certificate or select -SkipPurview.'
            }
            # EXO and Purview share the EXO module and conflict if connected simultaneously.
            # Disconnect the other before connecting.
            if ($svc -eq 'ExchangeOnline' -and $connectedServices.Contains('Purview')) {
                Write-AssessmentLog -Level INFO -Message "Disconnecting Purview before connecting ExchangeOnline" -Section $SectionName
                Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                $connectedServices.Remove('Purview') | Out-Null
            }
            elseif ($svc -eq 'Purview' -and $connectedServices.Contains('ExchangeOnline')) {
                # Preserve authoritative evidence before Purview replaces the EXO session.
                # A parallel run already captured it, and its workers scored that copy.
                if (-not $PreflightOnly -and $null -ne $assessmentEvidence -and -not ($parallel -and $assessmentEvidence.ContainsKey('ExchangeAudit'))) {
                    Save-ExchangeAuditEvidence -SectionName $SectionName
                }
                Write-AssessmentLog -Level INFO -Message "Disconnecting ExchangeOnline before connecting Purview" -Section $SectionName
                Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                $connectedServices.Remove('ExchangeOnline') | Out-Null
            }
            elseif ($svc -in @('ExchangeOnline', 'Purview')) {
                Disconnect-LeftoverExchangeSession -SectionName $SectionName
            }

            $connectParams = @{ Service = $svc }
            if ($TenantId) { $connectParams['TenantId'] = $TenantId }
            if ($ClientId) { $connectParams['ClientId'] = $ClientId }
            if ($CertificateThumbprint) { $connectParams['CertificateThumbprint'] = $CertificateThumbprint }
            # Portable app-only certificate inputs (cross-platform Exchange/Purview/Graph).
            if ($Certificate) { $connectParams['Certificate'] = $Certificate }
            if ($CertificatePath) { $connectParams['CertificatePath'] = $CertificatePath }
            if ($CertificatePassword) { $connectParams['CertificatePassword'] = $CertificatePassword }
            if ($ClientSecret) { $connectParams['ClientSecret'] = $ClientSecret }
            if ($UserPrincipalName -and $svc -ne 'Graph') {
                $connectParams['UserPrincipalName'] = $UserPrincipalName
            }

            if ($svc -eq 'Graph') {
                $connectParams['Scopes'] = @(@($graphScopes) + 'Organization.Read.All' | Select-Object -Unique)
            }

            if ($M365Environment -ne 'commercial') {
                $connectParams['M365Environment'] = $M365Environment
            }
            if ($ManagedIdentity) {
                $connectParams['ManagedIdentity'] = $true
            }
            if ($UseDeviceCode) {
                $connectParams['UseDeviceCode'] = $true
            }

            # Exchange/Purview interactive sign-in always skips the WAM broker. Graph signs in
            # first and loads its own msalruntime; the EXO module's broker then binds to that
            # copy and throws NullReferenceException in RuntimeBroker..ctor before any prompt
            # (AzureAD/microsoft-authentication-library-for-dotnet#6228). A live run showed a
            # retry with -DisableWAM after that failure still reaching the broker in the same
            # process, so it is set on the first connect. Connect-Service ignores the switch
            # for app-only, managed identity and Exchange device code sign-in.
            if ($svc -in @('ExchangeOnline', 'Purview', 'Teams')) { $connectParams['DisableWAM'] = $true }

            # Suppress noisy output during connection (skip when device code
            # is active — the user needs to see the code and URL).
            # Teams on macOS/Linux signs in with a device code (see Connect-Service), which
            # the user must see.
            $teamsDeviceCode = $svc -eq 'Teams' -and $IsWindows -eq $false -and -not $ClientId -and -not $ManagedIdentity
            $suppressOutput = -not $UseDeviceCode -and -not $teamsDeviceCode
            $prevConsoleOut = [Console]::Out
            $prevConsoleError = [Console]::Error
            if ($suppressOutput) {
                [Console]::SetOut([System.IO.TextWriter]::Null)
                [Console]::SetError([System.IO.TextWriter]::Null)
            }
            try {
                if ($suppressOutput) {
                    & $connectServicePath @connectParams 2>$null 6>$null
                }
                else {
                    & $connectServicePath @connectParams
                }
            }
            finally {
                if ($suppressOutput) {
                    [Console]::SetOut($prevConsoleOut)
                    [Console]::SetError($prevConsoleError)
                }
            }

            $connectedServices.Add($svc) | Out-Null
            # Sign-in outcomes feed the report's Permissions tab (_PermissionDeficits.json).
            if ($null -ne $serviceSignIns) { $serviceSignIns[$svc] = 'Connected' }
            Write-AssessmentLog -Level INFO -Message "Connected to $svc successfully." -Section $SectionName

            if ($svc -eq 'ExchangeOnline' -or ($svc -eq 'Purview' -and -not $SkipPurview)) {
                $expectedApp = if ($CertificateThumbprint -or $Certificate -or $CertificatePath) { $ClientId }
                Write-WorkloadCommandWarning -Service $svc -ActiveSections (@($Section) + $SectionName) -IssueList $issues `
                    -WorkloadAccess $workloadAccess -ExpectedTenantId $script:resolvedTenantId -ExpectedAppId $expectedApp
            }

            # Warn device code users about token lifetime risk
            if ($svc -eq 'Graph' -and $UseDeviceCode) {
                Write-Warning "Device code tokens have a limited lifetime. For multi-section assessments, use Interactive or Certificate auth to avoid mid-run token expiry."
            }

            # Validate Graph scopes once after first connection
            if ($svc -eq 'Graph' -and -not $script:graphPermissionsChecked) {
                $script:graphPermissionsChecked = $true
                if (Get-Command -Name Test-GraphPermissions -ErrorAction SilentlyContinue) {
                    # #812: pass assessment folder so the deficit map is written for
                    # the HTML Permissions panel + the evidence package to consume.
                    try {
                        Test-GraphPermissions -RequiredScopes $connectParams.Scopes -SectionScopeMap $sectionScopeMap `
                            -ActiveSections $Section -OutputFolder $assessmentFolder -SkipPurview:$SkipPurview -IssueList $issues
                    }
                    catch {
                        $message = "Graph connected, but permission checks could not finish. $($_.Exception.Message)"
                        Write-Host "    $([char]0x26A0) $message" -ForegroundColor Yellow
                        Write-AssessmentLog -Level WARN -Message $message -Section 'Setup'
                        if ($null -ne $issues) {
                            [void]$issues.Add([PSCustomObject]@{
                                Severity = 'WARNING'; Section = 'Setup'; Collector = 'Permission preflight'
                                Description = 'Permission checks could not finish'
                                ErrorMessage = $message; Action = 'Review the setup log and retry.'
                            })
                        }
                    }
                }
            }

            # Resolve tenant licenses for check gating (first Graph connection only)
            if ($svc -eq 'Graph' -and -not $script:tenantLicensesResolved) {
                $script:tenantLicensesResolved = $true
                try {
                    $licenseHelper = Join-Path -Path $projectRoot -ChildPath 'Common\Resolve-TenantLicenses.ps1'
                    if (Test-Path -Path $licenseHelper) {
                        . $licenseHelper
                        $tenantLicenses = Resolve-TenantLicenses
                        $script:tenantLicenses = $tenantLicenses
                        if (-not $PreflightOnly -and $tenantLicenses -and $tenantLicenses.ActiveServicePlans.Count -gt 0) {
                            # Re-initialize progress with license data for accurate check gating
                            if (Get-Command -Name Initialize-CheckProgress -ErrorAction SilentlyContinue) {
                                $reInitParams = @{
                                    ControlRegistry = $progressRegistry
                                    ActiveSections  = $Section
                                    TenantLicenses  = $tenantLicenses
                                }
                                if ($QuickScan) { $reInitParams['SeverityFilter'] = @('Critical', 'High') }
                                Initialize-CheckProgress @reInitParams
                            }
                        }
                    }
                }
                catch {
                    Write-AssessmentLog -Level WARN -Message "Could not resolve tenant licenses: $($_.Exception.Message). License gating disabled." -Section $SectionName
                }
            }

            # After first Graph connection, capture connected tenant domain for
            # later use (e.g. report headers, logging).
            if ($svc -eq 'Graph' -and -not $script:resolvedTenantDomain) {
                try {
                    $orgInfo = Get-MgOrganization -ErrorAction Stop | Select-Object -First 1
                    $initialDomain = $orgInfo.VerifiedDomains | Where-Object { $_.IsInitial -eq $true } | Select-Object -First 1
                    if ($initialDomain) {
                        $script:resolvedTenantDomain = $initialDomain.Name
                        $script:resolvedTenantId = $orgInfo.Id
                        $script:resolvedTenantDisplayName = $orgInfo.DisplayName
                        Write-AssessmentLog -Level INFO -Message "Connected tenant: $($script:resolvedTenantDisplayName) ($($script:resolvedTenantDomain)) [ID: $($script:resolvedTenantId)]" -Section $SectionName

                        # Keep the verified domains so DNS checks can still run when
                        # Exchange Online cannot connect (best-effort scan).
                        $script:graphVerifiedDomains = @($orgInfo.VerifiedDomains | Where-Object { $_.Name } | ForEach-Object {
                            [PSCustomObject]@{ DomainName = [string]$_.Name; DomainType = 'Authoritative' }
                        })

                        # Prefetch DNS records for all verified domains in background
                        # (runs while auth and other collectors proceed)
                        if (-not $PreflightOnly -and 'Email' -in $Section) {
                            $verifiedDomainNames = @($orgInfo.VerifiedDomains | ForEach-Object { $_.Name })
                            Write-AssessmentLog -Level INFO -Message "Prefetching DNS records for $($verifiedDomainNames.Count) verified domain(s) in background" -Section $SectionName
                            $script:dnsPrefetchJobs = @()
                            $dnsHelperPath = Join-Path -Path $projectRoot -ChildPath 'Common\Resolve-DnsRecord.ps1'
                            foreach ($vdName in $verifiedDomainNames) {
                                $script:dnsPrefetchJobs += Start-ThreadJob -ScriptBlock {
                                    . $using:dnsHelperPath
                                    $d      = $using:vdName
                                    $spf    = Resolve-DnsRecord -Name $d -Type TXT -ErrorAction SilentlyContinue
                                    $dmarc  = Resolve-DnsRecord -Name ('_dmarc.' + $d) -Type TXT -ErrorAction SilentlyContinue
                                    $dkim1  = Resolve-DnsRecord -Name ('selector1._domainkey.' + $d) -Type CNAME -ErrorAction SilentlyContinue
                                    $dkim2  = Resolve-DnsRecord -Name ('selector2._domainkey.' + $d) -Type CNAME -ErrorAction SilentlyContinue
                                    $mtaSts = Resolve-DnsRecord -Name ('_mta-sts.' + $d) -Type TXT -ErrorAction SilentlyContinue
                                    $tlsRpt = Resolve-DnsRecord -Name ('_smtp._tls.' + $d) -Type TXT -ErrorAction SilentlyContinue
                                    [PSCustomObject]@{
                                        Domain = $d; Spf = $spf; Dmarc = $dmarc
                                        Dkim1 = $dkim1; Dkim2 = $dkim2
                                        MtaSts = $mtaSts; TlsRpt = $tlsRpt
                                    }
                                }
                            }
                        }

                        # Phase B: Rename folder/files to include domain prefix if not already set
                        if (-not $PreflightOnly -and -not $script:domainPrefix -and $script:resolvedTenantDomain -match '^([^.]+)\.onmicrosoft\.(com|us)$') {
                            $script:domainPrefix = $Matches[1]
                            try {
                                # Rename assessment folder (updates both local and script scope)
                                $newFolderName = "Assessment_${timestamp}_$($script:domainPrefix)"
                                Rename-Item -Path $assessmentFolder -NewName $newFolderName -ErrorAction Stop
                                $script:assessmentFolder = Join-Path -Path $OutputFolder -ChildPath $newFolderName
                                $assessmentFolder = $script:assessmentFolder

                                # Update log path to reflect renamed folder BEFORE renaming the file
                                $oldLogName = Split-Path -Leaf $script:logFilePath
                                $script:logFilePath = Join-Path -Path $assessmentFolder -ChildPath $oldLogName

                                # Rename log file
                                $newLogName = "_Assessment-Log_$($script:domainPrefix).txt"
                                Rename-Item -Path $script:logFilePath -NewName $newLogName -ErrorAction Stop
                                $script:logFileName = $newLogName
                                $script:logFilePath = Join-Path -Path $assessmentFolder -ChildPath $newLogName

                                # Update log header with resolved domain prefix
                                $logContent = Get-Content -Path $script:logFilePath -Raw
                                $logContent = $logContent -creplace '(?m)(Domain:\s*)(\r?\n)', "`${1}$($script:domainPrefix)`${2}"
                                Set-Content -Path $script:logFilePath -Value $logContent -Encoding UTF8 -NoNewline

                                Write-AssessmentLog -Level INFO -Message "Renamed output to include tenant domain: $($script:domainPrefix)" -Section $SectionName
                            }
                            catch {
                                Write-AssessmentLog -Level WARN -Message "Could not rename output folder/files: $($_.Exception.Message)" -Section $SectionName
                            }
                        }
                    }
                }
                catch {
                    Write-AssessmentLog -Level WARN -Message "Could not resolve tenant info from Graph: $($_.Exception.Message)" -Section $SectionName
                }
            }
        }
        catch {
            $failedServices.Add($svc) | Out-Null
            if ($null -ne $serviceSignIns) { $serviceSignIns[$svc] = 'Failed' }

            # Extract clean one-liner for console
            $friendlyMsg = $_.Exception.Message
            if ($friendlyMsg -match '(.*?)(?:\r?\n|$)') {
                $friendlyMsg = $Matches[1]
            }
            if ($friendlyMsg.Length -gt 70) {
                $friendlyMsg = $friendlyMsg.Substring(0, 67) + '...'
            }

            Write-Host "    $([char]0x26A0) $svc connection failed (see log)" -ForegroundColor Yellow
            Write-AssessmentLog -Level ERROR -Message "$svc connection failed: $friendlyMsg" -Section $SectionName -Detail $_.Exception.ToString()

            $issues.Add([PSCustomObject]@{
                Severity     = 'ERROR'
                Section      = $SectionName
                Collector    = '(connection)'
                Description  = "$svc connection failed"
                ErrorMessage = $friendlyMsg
                Action       = if ($svc -eq 'Purview' -and $ManagedIdentity) { 'Use certificate authentication or select -SkipPurview.' }
                    else { Get-RecommendedAction -ErrorMessage $_.Exception.ToString() }
            })
        }
    }
}
