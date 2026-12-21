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
        Write-Host "    Connecting to $serviceDisplayName..." -ForegroundColor Yellow
        if (Get-Command -Name Update-ProgressStatus -ErrorAction SilentlyContinue) {
            Update-ProgressStatus -Message "Connecting to $serviceDisplayName..."
        }

        Write-AssessmentLog -Level INFO -Message "Connecting to $svc..." -Section $SectionName
        try {
            if ($svc -in @('ExchangeOnline', 'Purview', 'Teams') -and -not $connectedServices.Contains('Graph')) {
                throw "Graph authentication failed; $svc cannot safely load. Start a fresh session and resolve Graph authentication."
            }
            # EXO and Purview share the EXO module and conflict if connected simultaneously.
            # Disconnect the other before connecting.
            if ($svc -eq 'ExchangeOnline' -and $connectedServices.Contains('Purview')) {
                Write-AssessmentLog -Level INFO -Message "Disconnecting Purview before connecting ExchangeOnline" -Section $SectionName
                Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
                $connectedServices.Remove('Purview') | Out-Null
            }
            elseif ($svc -eq 'Purview' -and $connectedServices.Contains('ExchangeOnline')) {
                # Preserve authoritative evidence before Purview replaces the EXO session.
                if ($null -ne $assessmentEvidence) {
                    try {
                        . (Join-Path -Path $projectRoot -ChildPath 'Common/Get-ExoAuditConfig.ps1')
                        $assessmentEvidence.ExchangeAudit = Get-ExoAuditConfig -ExpectedTenantId $script:resolvedTenantId
                    }
                    catch {
                        $assessmentEvidence.ExchangeAudit = [PSCustomObject]@{ Error = $_.Exception.Message }
                        Write-AssessmentLog -Level WARN -Message "Could not capture Exchange audit evidence: $($_.Exception.Message)" -Section $SectionName
                    }
                }
                Write-AssessmentLog -Level INFO -Message "Disconnecting ExchangeOnline before connecting Purview" -Section $SectionName
                Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
                $connectedServices.Remove('ExchangeOnline') | Out-Null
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
                    Test-GraphPermissions -RequiredScopes $graphScopes -SectionScopeMap $sectionScopeMap `
                        -ActiveSections $Section -OutputFolder $assessmentFolder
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
                        if ($tenantLicenses -and $tenantLicenses.ActiveServicePlans.Count -gt 0) {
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
                        if ('Email' -in $Section) {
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
                        if (-not $script:domainPrefix -and $script:resolvedTenantDomain -match '^([^.]+)\.onmicrosoft\.(com|us)$') {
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
                Action       = Get-RecommendedAction -ErrorMessage $_.Exception.ToString()
            })
        }
    }
}
