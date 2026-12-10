[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Install', 'Remove', 'Status')]
    [string]$Action
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Windows DNS is configured per adapter. Apply the same settings to every
# Ethernet/Wi-Fi adapter; VPN and other virtual adapters manage their own DNS.
$ipv4Dns = @('8.8.8.8', '8.8.4.4')
$ipv6Dns = @('2001:4860:4860::8888', '2001:4860:4860::8844')
$googleDns = $ipv4Dns + $ipv6Dns
$dohTemplate = 'https://dns.google/dns-query'
$backupPath = Join-Path $PSScriptRoot 'windows-dns-backup.json'

foreach ($command in @(
    'Get-NetAdapter', 'Get-DnsClientServerAddress', 'Set-DnsClientServerAddress',
    'Get-CimInstance', 'Clear-DnsClientCache'
)) {
    if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
        throw "Windows DNS configuration is unavailable ($command is missing)."
    }
}

# Windows 10 identifies as version 10.0, just like Windows 11. Distinguish
# workstations by build number; Server 2022 (build 20348) still supports DoH.
$operatingSystem = Get-CimInstance -ClassName Win32_OperatingSystem
$isWindows10 = $operatingSystem.ProductType -eq 1 -and
    ([version]$operatingSystem.Version).Major -eq 10 -and
    [int]$operatingSystem.BuildNumber -lt 22000
$useDoh = -not $isWindows10
$canConfigureDoh = $useDoh
$dohCommands = @(
    'Get-DnsClientDohServerAddress', 'Add-DnsClientDohServerAddress',
    'Set-DnsClientDohServerAddress', 'Remove-DnsClientDohServerAddress'
)
if ($useDoh -and $Action -eq 'Install') {
    foreach ($command in $dohCommands) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) {
            $canConfigureDoh = $false
            Write-Warning "Windows native DoH is unavailable ($command is missing). Google DNS will still be configured; encryption is not guaranteed."
            break
        }
    }
    # Do not override an administrator's policy or report encryption while
    # Windows is explicitly prohibited from using DoH.
    $policyPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient'
    if (Test-Path -LiteralPath $policyPath) {
        $policy = Get-Item -LiteralPath $policyPath
        if ($policy.GetValue('DoHPolicy', $null) -eq 1 -or
            $policy.GetValue('DohPolicySetting', $null) -eq 1) {
            $canConfigureDoh = $false
            Write-Warning 'Windows DNS Client policy prohibits DoH. The policy will not be changed; Google DNS will still be configured without DoH.'
        }
    }
}

if (-not $WhatIfPreference -and $Action -ne 'Status') {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this script from an administrator PowerShell, or use service_install_steam_only.cmd.'
    }
}

function Get-AdapterBackup {
    param($Adapter, [object[]]$DnsEntries)

    $guid = ([guid]$Adapter.InterfaceGuid).ToString('B')
    $families = @(
        foreach ($entry in $DnsEntries) {
            $family = $entry.AddressFamily
            $service = if ($family -eq 2) { 'Tcpip' } else { 'Tcpip6' }
            $keyPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$service\Parameters\Interfaces\$guid"
            $staticDns = ''
            if (Test-Path -LiteralPath $keyPath) {
                $key = Get-Item -LiteralPath $keyPath
                $staticDns = [string]$key.GetValue('NameServer', '')
            }

            # Remember automatic DNS separately from the currently supplied
            # DHCP addresses so removal restores DHCP, not a stale static list.
            [pscustomobject]@{
                AddressFamily = $family
                Automatic = [string]::IsNullOrWhiteSpace($staticDns)
                Servers = @($staticDns -split '[,;\s]+' | Where-Object { $_ })
            }
        }
    )

    [pscustomobject]@{
        Guid = $guid
        Alias = [string]$Adapter.Name
        Families = $families
        DohSettings = @()
    }
}

function Initialize-DohInterfaceApi {
    if (-not ('GoodbyeDPI.Dns.InterfaceDohApi' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'windows_dns_native.cs')
    }
}

function Get-DohInterfaceState {
    param($Adapter, [int]$AddressFamily)
    Initialize-DohInterfaceApi
    [GoodbyeDPI.Dns.InterfaceDohApi]::Read([guid]$Adapter.InterfaceGuid, ($AddressFamily -eq 23))
}

function Set-DohInterfaceAutomatic {
    param($Adapter, [int]$AddressFamily, [string[]]$Servers, [bool]$AllowFallback = $false)
    Initialize-DohInterfaceApi
    [GoodbyeDPI.Dns.InterfaceDohApi]::Write([guid]$Adapter.InterfaceGuid, ($AddressFamily -eq 23),
        [GoodbyeDPI.Dns.InterfaceDohApi]::Automatic($Servers, $AllowFallback), $true)
}

function Assert-AdapterDnsServers {
    param($Adapter, [int]$AddressFamily, [string[]]$Servers)
    # The DNS provider can briefly return the previous/empty list after a write.
    # Read the single CIM instance directly: PowerShell 5.1 array-member
    # enumeration throws under StrictMode when ServerAddresses is empty.
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        try {
            $entries = @(Get-DnsClientServerAddress -InterfaceIndex $Adapter.InterfaceIndex | Where-Object {
                $_.AddressFamily -eq $AddressFamily
            })
            if ($entries.Count -eq 1) {
                $actual = @($entries[0].ServerAddresses | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $matches = $actual.Count -eq $Servers.Count
                foreach ($server in $Servers) {
                    if (@($actual | Where-Object { ([ipaddress]$_).Equals([ipaddress]$server) }).Count -ne 1) {
                        $matches = $false
                    }
                }
                if ($matches) { return }
                $detail = "Expected: $($Servers -join ', '); read back: $($actual -join ', ')."
            } else {
                $detail = "Expected one DNS interface; found $($entries.Count)."
            }
        } catch {
            $detail = $_.Exception.Message
        }
        if ($attempt -lt 9) { Start-Sleep -Milliseconds 250 }
    }
    throw "Google DNS address verification failed on '$($Adapter.Name)' (family $AddressFamily) after 10 checks. $detail"
}

function Restore-DohInterfaceState {
    param($Adapter, [int]$AddressFamily, $SavedSettings)
    Initialize-DohInterfaceApi
    $snapshot = New-Object GoodbyeDPI.Dns.DohSnapshot
    $snapshot.NameServers = $SavedSettings.NameServers
    $snapshot.Properties = @(
        foreach ($savedProperty in $SavedSettings.Properties) {
            $property = New-Object GoodbyeDPI.Dns.DohProperty
            $property.ServerIndex = $savedProperty.ServerIndex
            $property.Flags = $savedProperty.Flags
            $property.Template = $savedProperty.Template
            $property
        }
    )
    [GoodbyeDPI.Dns.InterfaceDohApi]::Write([guid]$Adapter.InterfaceGuid, ($AddressFamily -eq 23), $snapshot)
}

function Assert-DohInterfaceAutomatic {
    param($Adapter, [int]$AddressFamily, [string[]]$Servers)
    $settings = Get-DohInterfaceState -Adapter $Adapter -AddressFamily $AddressFamily
    $names = @($settings.NameServers -split '[,;\s]+' | Where-Object { $_ })
    if ($names.Count -ne $Servers.Count) {
        throw "DNS server verification failed on '$($Adapter.Name)' (family $AddressFamily)."
    }
    foreach ($server in $Servers) {
        $indexes = @(for ($i = 0; $i -lt $names.Count; $i++) {
            if (([ipaddress]$names[$i]).Equals([ipaddress]$server)) { $i }
        })
        $property = @($settings.Properties | Where-Object { $_.ServerIndex -in $indexes })
        if ($indexes.Count -ne 1 -or $property.Count -ne 1 -or
            ($property[0].Flags -band 1) -eq 0 -or ($property[0].Flags -band 4) -ne 0) {
            $readback = $settings | ConvertTo-Json -Depth 4 -Compress
            throw "DoH Automatic template verification failed for $server on '$($Adapter.Name)'. Read-back: $readback"
        }
    }
}

function Enable-DohFallback {
    param($Adapter, [int]$AddressFamily, [string[]]$Servers, [bool]$InterfaceAvailable)

    # Never restore adapter DNS to DHCP merely because encryption failed.
    # Allow normal DNS if DoH cannot be used, without removing working DoH.
    foreach ($address in $Servers) {
        try {
            Set-DohConfiguration -Address $address -Template $dohTemplate -AutoUpgrade $true -Fallback $true
        } catch {
            Write-Warning "Could not enable plaintext fallback for $address. DNS addresses are retained; check DNS connectivity. $($_.Exception.Message)"
        }
    }
    if ($InterfaceAvailable) {
        try {
            Set-DohInterfaceAutomatic -Adapter $Adapter -AddressFamily $AddressFamily -Servers $Servers -AllowFallback $true
        } catch {
            Write-Warning "Could not update interface DoH fallback on '$($Adapter.Name)'. DNS addresses are retained. $($_.Exception.Message)"
        }
    }
}

function Set-DohConfiguration {
    param([string]$Address, [string]$Template, [bool]$AutoUpgrade, [bool]$Fallback)

    $existing = @(Get-DnsClientDohServerAddress | Where-Object { $_.ServerAddress -eq $Address })
    $parameters = @{
        ServerAddress = $Address
        DohTemplate = $Template
        AutoUpgrade = $AutoUpgrade
        AllowFallbackToUdp = $Fallback
        ErrorAction = 'Stop'
    }
    if ($existing.Count -gt 0) {
        Set-DnsClientDohServerAddress @parameters | Out-Null
    } else {
        Add-DnsClientDohServerAddress @parameters | Out-Null
    }
}

function Restore-DnsConfiguration {
    param($State)

    $failures = New-Object 'System.Collections.Generic.List[string]'
    $skipped = New-Object 'System.Collections.Generic.List[string]'
    $adapters = @(Get-NetAdapter -IncludeHidden)
    $availableDns = @(Get-DnsClientServerAddress)
    foreach ($savedAdapter in $State.Adapters) {
        $adapter = @($adapters | Where-Object {
            ([guid]$_.InterfaceGuid).ToString('B') -eq $savedAdapter.Guid
        })
        if ($adapter.Count -eq 0 -or $adapter[0].Status -in @('Disabled', 'Not Present', 'NotPresent')) {
            $skipped.Add([string]$savedAdapter.Alias)
            Write-Warning "Adapter '$($savedAdapter.Alias)' is unavailable; its backup was retained."
            continue
        }
        foreach ($family in $savedAdapter.Families) {
            $dns = $availableDns | Where-Object {
                $_.InterfaceIndex -eq $adapter[0].InterfaceIndex -and $_.AddressFamily -eq $family.AddressFamily
            }
            if (-not $dns) {
                $skipped.Add("$($savedAdapter.Alias)/$($family.AddressFamily)")
                Write-Warning "DNS family $($family.AddressFamily) on '$($savedAdapter.Alias)' is unavailable; its backup was retained."
                continue
            }
            if ($savedAdapter.PSObject.Properties['DohSettings']) {
                foreach ($doh in @($savedAdapter.DohSettings | Where-Object { $_.AddressFamily -eq $family.AddressFamily })) {
                    try {
                        Restore-DohInterfaceState -Adapter $adapter[0] -AddressFamily $family.AddressFamily -SavedSettings $doh.Settings
                    } catch {
                        $failures.Add("$($savedAdapter.Alias)/$($family.AddressFamily) DoH: $($_.Exception.Message)")
                    }
                }
            }
            try {
                if ($family.Automatic) {
                    Set-DnsClientServerAddress -InputObject $dns -ResetServerAddresses
                } else {
                    Set-DnsClientServerAddress -InputObject $dns -ServerAddresses @($family.Servers)
                }
            } catch {
                $failures.Add("$($savedAdapter.Alias)/$($family.AddressFamily) DNS: $($_.Exception.Message)")
            }
        }
    }

    foreach ($server in $State.DohServers) {
        try {
            if ($server.Existed) {
                Set-DohConfiguration -Address $server.Address -Template $server.Template `
                    -AutoUpgrade $server.AutoUpgrade -Fallback $server.Fallback
            } elseif (@(Get-DnsClientDohServerAddress | Where-Object { $_.ServerAddress -eq $server.Address }).Count -gt 0) {
                Remove-DnsClientDohServerAddress -ServerAddress $server.Address -Confirm:$false
            }
        } catch {
            $failures.Add("$($server.Address) global DoH: $($_.Exception.Message)")
        }
    }
    Clear-DnsClientCache
    if ($failures.Count -gt 0) { throw ($failures -join '; ') }
    [pscustomobject]@{ Complete = $skipped.Count -eq 0; Skipped = $skipped.ToArray() }
}

function Remove-LegacySteamPolicy {
    # Migrate the earlier per-domain helper, if it was ever installed.
    if (Get-Command Get-DnsClientNrptRule -ErrorAction SilentlyContinue) {
        Get-DnsClientNrptRule | Where-Object {
            $_.Comment -eq 'GoodbyeDPI_SteamOnly.GoogleDNS.v1'
        } | ForEach-Object {
            Remove-DnsClientNrptRule -Name $_.Name -Force
        }
    }
}

$state = $null
if (Test-Path -LiteralPath $backupPath) {
    $state = Get-Content -LiteralPath $backupPath -Raw | ConvertFrom-Json
    if ($state.Version -notin @(1, 2) -or $state.ComputerName -ne $env:COMPUTERNAME) {
        throw "Unrecognized backup or backup from another computer: $backupPath"
    }
}

if ($Action -eq 'Remove') {
    if ($PSCmdlet.ShouldProcess('Windows DNS', 'Restore the saved DNS and DoH settings')) {
        if ($null -ne $state) {
            $restoration = Restore-DnsConfiguration -State $state
            if ($restoration.Complete) {
                Remove-Item -LiteralPath $backupPath
                Write-Host 'Previous Windows DNS settings restored.'
            } else {
                Write-Warning "Available adapters were restored. Backup retained for unavailable adapters: $($restoration.Skipped -join ', ')."
            }
        } else {
            Write-Host 'No Windows DNS backup was found; no adapter settings were changed.'
        }
        Remove-LegacySteamPolicy
    }
    return
}

$availableDns = @(Get-DnsClientServerAddress)
$bindings = @()
if ($Action -eq 'Install' -and (Get-Command Get-NetAdapterBinding -ErrorAction SilentlyContinue)) {
    try {
        $bindings = @(Get-NetAdapterBinding -ComponentID ms_tcpip, ms_tcpip6 -IncludeHidden -ErrorAction Stop)
    } catch {
        Write-Warning 'Could not read adapter protocol bindings. DNS configuration will be checked per address family.'
    }
}
$targets = @(
    foreach ($adapter in @(Get-NetAdapter -Physical)) {
        $entries = @($availableDns | Where-Object {
            $_.InterfaceIndex -eq $adapter.InterfaceIndex -and $_.AddressFamily -in @(2, 23)
        } | Sort-Object AddressFamily)
        $entries = @(
            foreach ($entry in $entries) {
                $component = if ($entry.AddressFamily -eq 2) { 'ms_tcpip' } else { 'ms_tcpip6' }
                $binding = @($bindings | Where-Object { $_.Name -eq $adapter.Name -and $_.ComponentID -eq $component })
                if ($binding.Count -eq 1 -and -not $binding[0].Enabled) {
                    $familyName = if ($entry.AddressFamily -eq 2) { 'IPv4' } else { 'IPv6' }
                    Write-Warning "Skipping $familyName on '$($adapter.Name)': the protocol binding is disabled."
                    continue
                }
                $entry
            }
        )
        if ($adapter.Status -in @('Disabled', 'Not Present', 'NotPresent') -or $entries.Count -eq 0) {
            Write-Warning "Skipping '$($adapter.Name)' (index $($adapter.InterfaceIndex)): no usable DNS interface."
            continue
        }
        [pscustomobject]@{ Adapter = $adapter; DnsEntries = $entries }
    }
)
if ($targets.Count -eq 0) {
    throw 'No configurable Ethernet/Wi-Fi DNS interfaces were found. Enable an adapter and its IPv4/IPv6 bindings, then retry.'
}

if ($Action -eq 'Status') {
    foreach ($target in $targets) {
        foreach ($entry in $target.DnsEntries) {
            $doh = $null
            $dohReadable = -not $useDoh
            if ($useDoh) {
                try {
                    $doh = Get-DohInterfaceState -Adapter $target.Adapter -AddressFamily $entry.AddressFamily
                    $dohReadable = $true
                } catch {
                    Write-Warning "Cannot read DoH settings on '$($target.Adapter.Name)'. DNS addresses can still be displayed. $($_.Exception.Message)"
                }
            }
            $names = @($entry.ServerAddresses)
            for ($i = 0; $i -lt $names.Count; $i++) {
                $properties = @(
                    if ($null -ne $doh) {
                        $nativeNames = @($doh.NameServers -split '[,;\s]+' | Where-Object { $_ })
                        $indexes = @(for ($j = 0; $j -lt $nativeNames.Count; $j++) {
                            if (([ipaddress]$nativeNames[$j]).Equals([ipaddress]$names[$i])) { $j }
                        })
                        $doh.Properties | Where-Object { $_.ServerIndex -in $indexes }
                    }
                )
                $flags = if ($properties.Count -gt 0) { $properties[0].Flags } else { 0 }
                [pscustomobject]@{
                    Adapter = $target.Adapter.Name
                    Family = if ($entry.AddressFamily -eq 2) { 'IPv4' } else { 'IPv6' }
                    Server = $names[$i]
                    DoH = if (-not $dohReadable) { 'Not verified' } elseif ($flags -band 1) { 'Automatic template' } elseif ($flags -band 2) { 'Manual template' } else { 'Off' }
                    PlaintextFallback = if (-not $dohReadable) { $null } elseif ($flags -band 3) { [bool]($flags -band 4) } else { $true }
                }
            }
        }
    }
    return
}

$dnsTransport = if ($canConfigureDoh) { 'best-effort DoH; retain DNS and allow plaintext fallback if DoH fails' } else { 'standard DNS; DoH unavailable or not requested' }
if (-not $PSCmdlet.ShouldProcess(($targets.Adapter.Name -join ', '), "Set Windows DNS to $($googleDns -join ', ') using $dnsTransport")) {
    return
}

if ($null -eq $state) {
    $state = [pscustomobject]@{
        Version = 2
        ComputerName = $env:COMPUTERNAME
        CreatedUtc = [DateTime]::UtcNow.ToString('o')
        Adapters = @()
        DohServers = @()
    }
}

# Record DoH settings only when configuring them. If Windows 10 is later
# upgraded to Windows 11, append the DoH backup without replacing the original
# adapter settings saved on Windows 10.
if ($canConfigureDoh -and @($state.DohServers).Count -eq 0) {
    try {
        $knownDoh = @(Get-DnsClientDohServerAddress)
        $state.DohServers = @(
            foreach ($address in $googleDns) {
                $previous = @($knownDoh | Where-Object { $_.ServerAddress -eq $address })
                [pscustomobject]@{
                    Address = $address
                    Existed = $previous.Count -gt 0
                    Template = if ($previous.Count -gt 0) { [string]$previous[0].DohTemplate } else { '' }
                    AutoUpgrade = if ($previous.Count -gt 0) { [bool]$previous[0].AutoUpgrade } else { $false }
                    Fallback = if ($previous.Count -gt 0) { [bool]$previous[0].AllowFallbackToUdp } else { $false }
                }
            }
        )
    } catch {
        $canConfigureDoh = $false
        Write-Warning "Could not back up global DoH settings; they will not be changed. Google DNS will still be configured. $($_.Exception.Message)"
    }
}

# Keep the first backup on reinstalls. Newly discovered adapters get their own
# original settings appended before any changes are made to them.
$dohInterfaceAvailable = @{}
foreach ($target in $targets) {
    $adapter = $target.Adapter
    $guid = ([guid]$adapter.InterfaceGuid).ToString('B')
    if (@($state.Adapters | Where-Object { $_.Guid -eq $guid }).Count -eq 0) {
        $state.Adapters = @($state.Adapters) + @(Get-AdapterBackup -Adapter $adapter -DnsEntries $target.DnsEntries)
    }
    $savedAdapter = $state.Adapters | Where-Object { $_.Guid -eq $guid } | Select-Object -First 1
    # A previously unbound IP family can appear on the same adapter later.
    # Save its original settings before configuring it for the first time.
    $missingEntries = @($target.DnsEntries | Where-Object {
        $entry = $_
        @($savedAdapter.Families | Where-Object { $_.AddressFamily -eq $entry.AddressFamily }).Count -eq 0
    })
    if ($missingEntries.Count -gt 0) {
        $additionalBackup = Get-AdapterBackup -Adapter $adapter -DnsEntries $missingEntries
        $savedAdapter.Families = @($savedAdapter.Families) + @($additionalBackup.Families)
    }
    if (-not $savedAdapter.PSObject.Properties['DohSettings']) {
        $savedAdapter | Add-Member -MemberType NoteProperty -Name DohSettings -Value @()
    }
    if ($canConfigureDoh) {
        foreach ($entry in $target.DnsEntries) {
            $interfaceKey = "$guid/$($entry.AddressFamily)"
            try {
                $currentDoh = Get-DohInterfaceState -Adapter $adapter -AddressFamily $entry.AddressFamily
                $dohInterfaceAvailable[$interfaceKey] = $true
                if (@($savedAdapter.DohSettings | Where-Object { $_.AddressFamily -eq $entry.AddressFamily }).Count -eq 0) {
                    $savedAdapter.DohSettings = @($savedAdapter.DohSettings) + @([pscustomobject]@{
                        AddressFamily = $entry.AddressFamily
                        Settings = $currentDoh
                    })
                }
            } catch {
                $dohInterfaceAvailable[$interfaceKey] = $false
                Write-Warning "Interface DoH is unavailable on '$($adapter.Name)' (family $($entry.AddressFamily)); Google DNS will still be configured. $($_.Exception.Message)"
            }
        }
    }
}
$state.Version = 2
$state | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $backupPath -Encoding UTF8

# IPv6 is optional: Windows can expose a DNS CIM instance even when IPv6
# cannot be configured. Its failure must not roll back working IPv4 DNS.
# Do not enable bindings or require an IPv6 Internet route to configure DNS.
try {
    foreach ($target in $targets) {
        $configuredEntries = @()
        foreach ($entry in $target.DnsEntries) {
            $servers = if ($entry.AddressFamily -eq 2) { $ipv4Dns } else { $ipv6Dns }
            $beforeAttempt = Get-AdapterBackup -Adapter $target.Adapter -DnsEntries @($entry)
            try {
                Set-DnsClientServerAddress -InputObject $entry -ServerAddresses $servers
                Assert-AdapterDnsServers -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers
                $configuredEntries += $entry
            } catch {
                if ($entry.AddressFamily -ne 23) { throw }
                Write-Warning "Skipping IPv6 DNS on '$($target.Adapter.Name)': $($_.Exception.Message) Other configured DNS families are retained."
                # Undo only this unsuccessful IPv6 attempt, using its immediate
                # pre-install settings. Keep the first recovery backup intact.
                try {
                    $previous = $beforeAttempt.Families[0]
                    if ($previous.Automatic) {
                        Set-DnsClientServerAddress -InputObject $entry -ResetServerAddresses
                    } else {
                        Set-DnsClientServerAddress -InputObject $entry -ServerAddresses @($previous.Servers)
                    }
                } catch {
                    Write-Warning "Could not restore the skipped IPv6 family on '$($target.Adapter.Name)'. Keep '$backupPath' for recovery. $($_.Exception.Message)"
                }
            }
        }
        # DoH and its verification must only run on successfully configured
        # families; retrying a skipped IPv6 family would fail the install again.
        $target.DnsEntries = $configuredEntries
    }
    if (@($targets | ForEach-Object { $_.DnsEntries }).Count -eq 0) {
        throw 'Google DNS could not be configured on any available address family.'
    }
} catch {
    $installError = $_
    try {
        $restoration = Restore-DnsConfiguration -State $state
        if (-not $restoration.Complete) {
            Write-Warning "Rollback restored available adapters; backup retained for: $($restoration.Skipped -join ', ')."
        }
    } catch {
        Write-Warning "DNS rollback was incomplete. Backup retained at '$backupPath'. Run this helper with -Action Remove to retry. $($_.Exception.Message)"
    }
    throw $installError
}

$verifiedDohFamilies = 0
$totalFamilies = @($targets | ForEach-Object { $_.DnsEntries }).Count
if ($canConfigureDoh) {
    $globalDohReady = $true
    $configuredAddresses = @($targets | ForEach-Object {
        foreach ($entry in $_.DnsEntries) {
            if ($entry.AddressFamily -eq 2) { $ipv4Dns } else { $ipv6Dns }
        }
    } | Select-Object -Unique)
    foreach ($address in $configuredAddresses) {
        try {
            Set-DohConfiguration -Address $address -Template $dohTemplate -AutoUpgrade $true -Fallback $false
        } catch {
            $globalDohReady = $false
            Write-Warning "DoH server setup failed for $address; Google DNS addresses are retained. $($_.Exception.Message)"
        }
    }
    foreach ($target in $targets) {
        foreach ($entry in $target.DnsEntries) {
            $servers = if ($entry.AddressFamily -eq 2) { $ipv4Dns } else { $ipv6Dns }
            $guid = ([guid]$target.Adapter.InterfaceGuid).ToString('B')
            $interfaceAvailable = [bool]$dohInterfaceAvailable["$guid/$($entry.AddressFamily)"]
            $verified = $false
            if ($globalDohReady -and $interfaceAvailable) {
                try {
                    Set-DohInterfaceAutomatic -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers
                    Assert-DohInterfaceAutomatic -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers
                    $verified = $true
                    $verifiedDohFamilies++
                } catch {
                    Write-Warning "$($_.Exception.Message) Google DNS addresses are retained; plaintext fallback will be requested."
                }
            }
            if (-not $verified) {
                Enable-DohFallback -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers -InterfaceAvailable $interfaceAvailable
            }
            # Optional native DoH writes must not silently alter or clear DNS.
            try {
                Assert-AdapterDnsServers -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers
            } catch {
                Set-DnsClientServerAddress -InputObject $entry -ServerAddresses $servers
                Assert-AdapterDnsServers -Adapter $target.Adapter -AddressFamily $entry.AddressFamily -Servers $servers
            }
        }
    }
}
try { Remove-LegacySteamPolicy } catch { Write-Warning "Could not remove an obsolete Steam DNS policy. $($_.Exception.Message)" }
try { Clear-DnsClientCache } catch { Write-Warning "DNS addresses are configured, but the cache could not be cleared. $($_.Exception.Message)" }

foreach ($target in $targets) {
    $familyNames = @($target.DnsEntries | ForEach-Object { if ($_.AddressFamily -eq 2) { 'IPv4' } else { 'IPv6' } })
    if ($familyNames.Count -gt 0) {
        Write-Host "Google DNS configured on '$($target.Adapter.Name)': $($familyNames -join ', ')."
    }
}
if ($useDoh -and $verifiedDohFamilies -eq $totalFamilies) {
    Write-Host 'DoH Automatic template verified; plaintext fallback disabled on configured interfaces.'
} elseif ($useDoh) {
    Write-Warning 'DoH could not be verified on every interface. Google DNS addresses were NOT rolled back; queries may use unencrypted DNS.'
} else {
    Write-Host 'Windows 10 uses standard DNS without DoH.'
}
Write-Host "Previous settings saved to: $backupPath"
