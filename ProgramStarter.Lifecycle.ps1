# Lifecycle policy, shared-target protection and watchdog state (PowerShell 5.1).
function New-LifecyclePolicy {
    [pscustomobject]@{ watchdog=$false; stopTimeoutSeconds=30; protectFromStop=$false }
}
function Convert-LifecyclePolicy($policy) {
    if ($null -eq $policy -or $policy.watchdog -isnot [bool] -or $policy.protectFromStop -isnot [bool]) { throw 'Invalid lifecycle policy.' }
    $seconds=0
    if (-not [int]::TryParse([string]$policy.stopTimeoutSeconds,[ref]$seconds) -or $seconds -lt 5 -or $seconds -gt 120) { throw 'Stop timeout must be 5 to 120 seconds.' }
    [pscustomobject]@{watchdog=$policy.watchdog;stopTimeoutSeconds=$seconds;protectFromStop=$policy.protectFromStop}
}
function Test-OverlappingTarget($a,$b) {
    if ($a.id -eq $b.id -or $a.process -ine $b.process) { return $false }
    if (-not $a.processPath -or -not $b.processPath) { return $true }
    $first=ConvertTo-MatchPath $a.processPath; $second=ConvertTo-MatchPath $b.processPath
    return (-not $first -or -not $second -or $first -ieq $second)
}
function Test-SharedMembership($program,$groups,$profiles) {
    $groupCount=@($groups | Where-Object {$program.id -in $_.members}).Count
    $profileCount=@($profiles | Where-Object {$program.id -in @($_.steps | ForEach-Object {$_.programId})}).Count
    return ($groupCount -gt 1 -or $profileCount -gt 1)
}
function Get-StopProtection($program,$programs,$groups,$profiles,[bool]$bulk) {
    if ($program.lifecyclePolicy.protectFromStop) { return 'Protected by lifecycle policy.' }
    if (-not $program.processPath -or -not (ConvertTo-MatchPath $program.processPath)) { return 'A verified executable path is required for stop/restart.' }
    foreach ($other in $programs) {
        if (Test-OverlappingTarget $program $other) { return 'Another configured application overlaps this process detection target.' }
        if ($program.id -in $other.launchPolicy.dependencies) {
            if ((Get-LaunchProcessStatus $other) -ne 'Not running') { return "Dependent application '$($other.name)' may still be running." }
        }
    }
    if ($bulk -and (Test-SharedMembership $program $groups $profiles)) { return 'Shared by multiple groups or launch profiles.' }
    return ''
}
function Request-GracefulProgramClose($program) {
    # Do not stop by name, force-kill, elevate, or touch another Windows session.
    $target=ConvertTo-MatchPath $program.processPath
    if (-not $target) { throw 'A verified executable path is required.' }
    $matches=@()
    foreach ($process in @(Get-SessionProcesses)) {
        if ($process.ProcessName -ine $program.process) { continue }
        $path=''
        try { $path=ConvertTo-MatchPath $process.Path } catch {}
        if (-not $path) { throw 'A same-name process path could not be verified. Close the application manually.' }
        if ($path -ieq $target) { $matches+=@($process) }
    }
    if ($matches.Count -ne 1) { throw 'Expected exactly one matching process. Close it manually if necessary.' }
    $p=$matches[0]
    if ($p.Id -eq $PID) { throw 'Cannot close Program Starter itself via application controls.' }
    # Pin the process handle before rechecking identity; never choose a replacement PID.
    $null=$p.Handle
    if ($p.HasExited -or (ConvertTo-MatchPath $p.Path) -ine $target -or $p.SessionId -ne $script:SessionId) { throw 'Process identity changed before close.' }
    if (-not $p.CloseMainWindow()) { throw 'No closable main window. Close the application manually.' }
}
function New-WatchdogState {
    @{ armed=$false; missingSince=$null; attempts=@() }
}
function Test-WatchdogTrigger($state,[string]$status,[datetime]$now) {
    # One attempt per observed running cycle, no retry on a failed launch.
    # The hourly cap also prevents rapidly crashing apps from looping forever.
    $state.attempts=@($state.attempts | Where-Object {($now-$_).TotalMinutes -lt 60})
    if ($status -eq 'Running') { $state.armed=$true; $state.missingSince=$null; return $false }
    if ($status -ne 'Not running') { $state.missingSince=$null; return $false }
    if (-not $state.armed -or $state.attempts.Count -ge 3) { return $false }
    if ($null -eq $state.missingSince) { $state.missingSince=$now; return $false }
    if (($now-$state.missingSince).TotalSeconds -lt 10) { return $false }
    $state.armed=$false; $state.missingSince=$null; $state.attempts+=@($now)
    return $true
}
function Test-InstanceRestartAllowed([bool]$busy,[bool]$dialogOpen,$pending,[datetime]$now) {
    if ($busy -or $dialogOpen) { return $false }
    foreach ($value in $pending.Values) { if ($value -gt $now) { return $false } }
    return $true
}
