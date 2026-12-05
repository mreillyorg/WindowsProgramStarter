# Pure configuration/detection functions plus filesystem helpers (Windows PowerShell 5.1).
function ConvertTo-MatchPath([string]$value) {
    if (-not $value.Trim()) { return '' }
    try {
        $expanded = Expand-PathValue $value
        if ($expanded -notmatch '^(?:[a-zA-Z]:[\\/]|\\\\[^\\]+\\[^\\]+\\)') { return '' }
        return ([IO.Path]::GetFullPath($expanded)).TrimEnd('\')
    } catch { return '' }
}
function Get-ProcessSnapshot([string[]]$names, [switch]$AllPaths, [string[]]$pathNames, [switch]$IncludeUptime, [switch]$IncludeMemory, [switch]$IncludeWindow) {
    foreach ($p in @(Get-SessionProcesses)) {
        try {
            $name = $p.ProcessName
            if ($null -ne $names -and $name -notin $names) { continue }
            $path = ''
            # Access executable paths only for discovery or explicit path-based detection.
            if ($AllPaths -or $name -in $pathNames) {
                try { $candidate = $p.Path; if ($candidate) { $path = ConvertTo-MatchPath $candidate } } catch {}
            }
            $startedAt = $null; $workingSet = $null
            if ($IncludeUptime) { try { $startedAt = $p.StartTime } catch {} }
            if ($IncludeMemory) { try { $workingSet = [long]$p.WorkingSet64 } catch {} }
            $hasWindow = $false
            if ($IncludeWindow) { try { $hasWindow = $p.MainWindowHandle -ne [IntPtr]::Zero } catch {} }
            [pscustomobject]@{ name = $name; path = [string]$path; start = $startedAt; memory = $workingSet; hasWindow = $hasWindow }
        } catch {}
    }
}
function Get-DetectionKey($program) {
    if ($program.processPath) { return ('path:' + (ConvertTo-MatchPath $program.processPath)) }
    return ('name:' + $program.process)
}
function Get-ProgramStatus($program, $snapshot) {
    $matches = @($snapshot | Where-Object { $_.name -ieq $program.process })
    $key = Get-DetectionKey $program
    $found = $matches.Count -gt 0
    if ($program.processPath) {
        $target = ConvertTo-MatchPath $program.processPath
        if (-not $target) { return 'Invalid path' }
        $found = @($matches | Where-Object { $_.path -and $_.path -ieq $target }).Count -gt 0
    }
    if ($found) {
        $script:Pending.Remove($key)
        return 'Running'
    }
    # Different exact paths remain independent. A filename-only entry overlaps
    # any exact path with that filename, so avoid a duplicate during cooldown.
    $keys = @($key)
    if ($program.processPath) {
        $keys += ('name:' + $program.process)
    } else {
        foreach ($pendingKey in @($script:Pending.Keys)) {
            if ($pendingKey.StartsWith('path:',[StringComparison]::OrdinalIgnoreCase)) {
                $pendingName = Normalize-ProcessName ([IO.Path]::GetFileName($pendingKey.Substring(5)))
                if ($pendingName -ieq $program.process) { $keys += $pendingKey }
            }
        }
    }
    foreach ($pendingKey in $keys) {
        if ($script:Pending.ContainsKey($pendingKey)) {
            if ([datetime]::Now -lt $script:Pending[$pendingKey]) { return 'Starting' }
            $script:Pending.Remove($pendingKey)
        }
    }
    if ($program.processPath -and @($matches | Where-Object { -not $_.path }).Count -gt 0) {
        return 'Path unknown'
    }
    return 'Not running'
}
function Convert-Config($raw) {
    if ($null -eq $raw -or $raw.version -notin @(1,2,3,4) -or -not $raw.PSObject.Properties['programs']) {
        throw 'Unsupported or invalid configuration version.'
    }
    $programs = @()
    $groups = @()
    $profiles = @()
    $ids = @{}
    foreach ($p in @($raw.programs | Where-Object { $null -ne $_ })) {
        if (-not $p.id -or -not $p.name -or -not $p.process -or -not $p.starter -or $ids.ContainsKey([string]$p.id)) {
            throw 'Invalid or duplicate application entry.'
        }
        $ids[[string]$p.id] = $true
        $programs += [pscustomobject]@{
            id = [string]$p.id; name = [string]$p.name
            process = (Normalize-ProcessName ([string]$p.process))
            starter = [string]$p.starter; arguments = [string]$p.arguments
            workingDirectory = [string]$p.workingDirectory
            launchPolicy = if ($raw.version -ge 3) { Convert-LaunchPolicy $p.launchPolicy } else { New-LaunchPolicy }
            lifecyclePolicy = if ($raw.version -eq 4) { Convert-LifecyclePolicy $p.lifecyclePolicy } else { New-LifecyclePolicy }
            processPath = if ($raw.version -ge 2) { [string]$p.processPath } else { '' }
        }
    }
    Assert-LaunchDependencies $programs
    $tray = $false
    if ($raw.version -ge 2) {
        foreach ($property in @('groups','profiles','settings')) {
            if (-not $raw.PSObject.Properties[$property]) { throw "Missing configuration property: $property" }
        }
        foreach ($kind in @('groups','profiles')) {
            $collectionIds = @{}; $names = @{}
            foreach ($entry in @($raw.$kind | Where-Object { $null -ne $_ })) {
                if (-not $entry.id -or -not $entry.name -or $collectionIds.ContainsKey([string]$entry.id) -or $names.ContainsKey([string]$entry.name)) {
                    throw "Invalid or duplicate $kind entry."
                }
                $collectionIds[[string]$entry.id] = $true
                $names[[string]$entry.name] = $true
                $seen = @{}
                if ($kind -eq 'groups') {
                    if (-not $entry.PSObject.Properties['members']) { throw 'Group membership is missing.' }
                    $members = @()
                    foreach ($id in @($entry.members | Where-Object { $null -ne $_ })) {
                        if (-not $ids.ContainsKey([string]$id) -or $seen.ContainsKey([string]$id)) { throw 'Invalid or duplicate group member.' }
                        $seen[[string]$id] = $true; $members += [string]$id
                    }
                    $groups += [pscustomobject]@{ id = [string]$entry.id; name = [string]$entry.name; members = $members }
                } else {
                    if (-not $entry.PSObject.Properties['steps']) { throw 'Profile steps are missing.' }
                    $steps = @()
                    foreach ($step in @($entry.steps | Where-Object { $null -ne $_ })) {
                        $id = [string]$step.programId
                        $delay = 0
                        if (-not [int]::TryParse([string]$step.delaySeconds,[ref]$delay) -or $delay -lt 0 -or $delay -gt 3600 -or -not $ids.ContainsKey($id) -or $seen.ContainsKey($id)) { throw 'Invalid or duplicate profile step.' }
                        $seen[$id] = $true
                        $steps += [pscustomobject]@{ programId = $id; delaySeconds = $delay }
                    }
                    $profiles += [pscustomobject]@{ id = [string]$entry.id; name = [string]$entry.name; steps = $steps }
                }
            }
        }
        if ($null -eq $raw.settings -or $raw.settings.trayMode -isnot [bool]) { throw 'Invalid tray setting.' }
        $tray = $raw.settings.trayMode
    }
    return [pscustomobject]@{ version = 4; programs = $programs; groups = $groups; profiles = $profiles; settings = [pscustomobject]@{ trayMode = $tray } }
}
function New-Config($programs,$groups,$profiles,[bool]$tray) {
    return [pscustomobject]@{
        version = 4
        programs = @($programs | Where-Object { $null -ne $_ })
        groups = @($groups | Where-Object { $null -ne $_ })
        profiles = @($profiles | Where-Object { $null -ne $_ })
        settings = [pscustomobject]@{ trayMode = $tray }
    }
}
function Save-Config($config) {
    # Validate before writing; replace atomically and preserve previous version.
    $validated = Convert-Config $config
    [void][IO.Directory]::CreateDirectory($script:ConfigDir)
    $temp = Join-Path $script:ConfigDir ([guid]::NewGuid().ToString() + '.tmp')
    try {
        $json = ConvertTo-Json -InputObject $validated -Depth 12
        [IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($script:ConfigPath)) {
            [IO.File]::Replace($temp, $script:ConfigPath, ($script:ConfigPath + '.bak'))
        } else {
            [IO.File]::Move($temp, $script:ConfigPath)
        }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}
function Load-Config {
    if (-not (Test-Path -LiteralPath $script:ConfigPath -PathType Leaf)) {
        return (New-Config @() @() @() $false)
    }
    $raw = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $config = Convert-Config $raw
    if ($raw.version -lt 4) {
        # Never overwrite an original migration backup.
        $backup = $script:ConfigPath + ('.v' + $raw.version + '.bak')
        if (-not [IO.File]::Exists($backup)) { [IO.File]::Copy($script:ConfigPath, $backup, $false) }
        Save-Config $config
        $script:Migrated = $true
        $script:MigratedFrom = $raw.version
    }
    return $config
}
function Remove-DanglingMemberships($programs,$groups,$profiles) {
    $ids = @($programs | ForEach-Object { $_.id })
    $newGroups = foreach ($g in $groups) {
        [pscustomobject]@{ id = $g.id; name = $g.name; members = @($g.members | Where-Object { $_ -in $ids }) }
    }
    $newProfiles = foreach ($p in $profiles) {
        [pscustomobject]@{ id = $p.id; name = $p.name; steps = @($p.steps | Where-Object { $_.programId -in $ids }) }
    }
    return [pscustomobject]@{ groups = @($newGroups); profiles = @($newProfiles) }
}
