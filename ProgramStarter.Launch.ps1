# Launch policy validation and on-demand readiness probes (PowerShell 5.1).
function New-LaunchPolicy {
    [pscustomobject]@{
        dependencies = @(); startupGraceSeconds = 60; dependencyTimeoutSeconds = 60
        readinessMode = 'Process'; readinessTarget = ''; waitForReadiness = $false; readinessTimeoutSeconds = 60
    }
}
function Convert-LaunchPolicy($policy) {
    if ($null -eq $policy -or $policy.waitForReadiness -isnot [bool] -or -not $policy.PSObject.Properties['dependencies']) {
        throw 'Invalid or missing launch policy.'
    }
    $result = New-LaunchPolicy
    foreach ($key in @('startupGraceSeconds','dependencyTimeoutSeconds','readinessTimeoutSeconds')) {
        $value = 0
        if (-not [int]::TryParse([string]$policy.$key,[ref]$value) -or $value -lt 1 -or $value -gt 3600) {
            throw "Invalid launch policy: $key must be between 1 and 3600 seconds."
        }
        $result.$key = $value
    }
    if ($policy.readinessMode -isnot [string] -or $policy.readinessMode -notin @('Process','Window','Service','Tcp','File')) { throw 'Unknown readiness mode.' }
    $result.readinessMode = @('Process','Window','Service','Tcp','File') | Where-Object { $_ -eq $policy.readinessMode } | Select-Object -First 1
    $target = ([string]$policy.readinessTarget).Trim()
    switch ($result.readinessMode) {
        'Service' { if (-not $target -or $target -match '[*?\[\]]') { throw 'Enter the exact Windows service name (not a wildcard).' } }
        'Tcp' {
            $port = 0
            if (-not [int]::TryParse($target,[ref]$port) -or $port -lt 1 -or $port -gt 65535) { throw 'Enter a local TCP port between 1 and 65535.' }
            $target = [string]$port
        }
        'File' {
            if ((Expand-PathValue $target) -notmatch '^[a-zA-Z]:[\\/]') { throw 'Enter a full local drive path for the readiness file/folder.' }
        }
        default { $target = '' }
    }
    $result.readinessTarget = $target
    $result.waitForReadiness = $policy.waitForReadiness
    $seen = @{}
    foreach ($id in @($policy.dependencies)) {
        if ($id -isnot [string] -or -not $id.Trim() -or $seen.ContainsKey($id)) { throw 'Invalid or duplicate dependency.' }
        $seen[$id] = $true
        $result.dependencies += $id
    }
    return $result
}
function Assert-LaunchDependencies($programs) {
    # Kahn's algorithm: reject missing references, self references and cycles.
    $remaining = @{}
    foreach ($p in $programs) { $remaining[$p.id] = @($p.launchPolicy.dependencies) }
    foreach ($p in $programs) {
        foreach ($id in $p.launchPolicy.dependencies) {
            if ($id -eq $p.id -or -not $remaining.ContainsKey($id)) { throw "Invalid dependency for $($p.name)." }
        }
    }
    while ($remaining.Count) {
        $ready = @($remaining.Keys | Where-Object { $remaining[$_].Count -eq 0 })
        if (-not $ready.Count) { throw 'Circular launch dependencies are not allowed.' }
        foreach ($id in $ready) { $remaining.Remove($id) }
        foreach ($id in @($remaining.Keys)) { $remaining[$id] = @($remaining[$id] | Where-Object { $_ -notin $ready }) }
    }
}
function Remove-DanglingDependencies($programs) {
    $ids = @($programs | ForEach-Object { $_.id })
    foreach ($p in $programs) {
        $copy = $p | Select-Object *
        $copy.launchPolicy = Convert-LaunchPolicy $p.launchPolicy
        $copy.launchPolicy.dependencies = @($copy.launchPolicy.dependencies | Where-Object { $_ -in $ids })
        $copy
    }
}
function Get-LaunchProcessStatus($program) {
    $paths = @()
    if ($program.processPath) { $paths = @($program.process) }
    Get-ProgramStatus $program @(Get-ProcessSnapshot -Names @($program.process) -PathNames $paths)
}
function Test-LocalTcpPort([int]$port) {
    # No DNS or remote network lookup. Bound the wait on a loopback connection.
    $client = New-Object Net.Sockets.TcpClient
    $operation = $null; $handle = $null
    try {
        $operation = $client.BeginConnect([Net.IPAddress]::Loopback,$port,$null,$null)
        $handle = $operation.AsyncWaitHandle
        if (-not $handle.WaitOne(100)) { return $false }
        $client.EndConnect($operation)
        return $client.Connected
    } catch { return $false }
    finally {
        $client.Close()
        if ($handle) { $handle.Close() }
    }
}
function Test-ProgramReady($program) {
    $policy = $program.launchPolicy
    $paths = @()
    if ($program.processPath) { $paths = @($program.process) }
    $snapshot = @(Get-ProcessSnapshot -Names @($program.process) -PathNames $paths -IncludeWindow:($policy.readinessMode -eq 'Window'))
    if ((Get-ProgramStatus $program $snapshot) -ne 'Running') { return $false }
    try {
        switch ($policy.readinessMode) {
            'Process' { return $true }
            'Window' {
                $matching = @($snapshot | Where-Object { $_.name -ieq $program.process -and $_.hasWindow })
                if ($program.processPath) {
                    $target = ConvertTo-MatchPath $program.processPath
                    $matching = @($matching | Where-Object { $_.path -and $_.path -ieq $target })
                }
                return ($matching.Count -gt 0)
            }
            'Service' { return ((Get-Service -Name $policy.readinessTarget -ErrorAction Stop).Status -eq 'Running') }
            'Tcp' { return (Test-LocalTcpPort ([int]$policy.readinessTarget)) }
            'File' { return (Test-Path -LiteralPath (Expand-PathValue $policy.readinessTarget) -ErrorAction Stop) }
            default { return $false }
        }
    } catch { return $false }
}
