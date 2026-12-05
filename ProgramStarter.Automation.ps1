# Command-line, local single-instance mailbox and portable configuration helpers.

function New-CommandSpec([string]$profileName,[string]$profileId,[string]$groupName,[bool]$runMissing,[bool]$checkOnly,[bool]$startHidden,[bool]$asJson) {
    $selectors = 0
    foreach ($value in @($profileName,$profileId,$groupName)) { if ($value) { $selectors++ } }
    if ($selectors -gt 1) { throw 'Use only one of -Profile, -ProfileId or -Group.' }
    if ($checkOnly -and ($runMissing -or $startHidden)) { throw '-CheckOnly cannot be combined with -RunMissing or -StartHidden.' }
    if ($asJson -and -not $checkOnly) { throw '-AsJson requires -CheckOnly.' }
    if ($groupName -and -not ($runMissing -or $checkOnly)) { throw '-Group requires -RunMissing or -CheckOnly.' }
    $scope = if ($profileName) { 'profile-name' } elseif ($profileId) { 'profile-id' } elseif ($groupName) { 'group' } else { 'all' }
    $target = if ($profileName) { $profileName } elseif ($profileId) { $profileId } elseif ($groupName) { $groupName } else { '' }
    $action = if ($checkOnly) { 'check' } elseif ($runMissing -or $profileName -or $profileId) { 'run' } elseif ($startHidden) { 'hidden' } else { 'open' }
    return [pscustomobject]@{ action=$action; scope=$scope; target=$target; startHidden=$startHidden; asJson=$asJson }
}
function Resolve-CommandSteps($config,$spec) {
    $programs = @($config.programs)
    if ($spec.scope -in @('profile-name','profile-id')) {
        $launchProfile = if ($spec.scope -eq 'profile-id') {
            $config.profiles | Where-Object { $_.id -eq $spec.target } | Select-Object -First 1
        } else { $config.profiles | Where-Object { $_.name -eq $spec.target } | Select-Object -First 1 }
        if (-not $launchProfile) { throw "Launch profile not found: $($spec.target)" }
        $steps = foreach ($entry in $launchProfile.steps) {
            $p = $programs | Where-Object { $_.id -eq $entry.programId } | Select-Object -First 1
            if ($p) { [pscustomobject]@{ program=$p; delaySeconds=[int]$entry.delaySeconds } }
        }
        return [pscustomobject]@{ label=$launchProfile.name; steps=@($steps | Where-Object { $_ }) }
    }
    $label = 'All configured programs'
    if ($spec.scope -eq 'group') {
        $group = $config.groups | Where-Object { $_.name -eq $spec.target } | Select-Object -First 1
        if (-not $group) { throw "Program group not found: $($spec.target)" }
        $programs = @($programs | Where-Object { $_.id -in $group.members })
        $label = $group.name
    } elseif ($spec.scope -ne 'all') { throw 'Unsupported command scope.' }
    $steps = @($programs | ForEach-Object { [pscustomobject]@{ program=$_; delaySeconds=0 } })
    return [pscustomobject]@{ label=$label; steps=$steps }
}
function Read-PortableConfig([string]$path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Configuration file not found: $path" }
    $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    return (Convert-Config $raw)
}
function Export-PortableConfig($config,[string]$path) {
    $validated = Convert-Config $config
    $full = [IO.Path]::GetFullPath($path)
    $folder = [IO.Path]::GetDirectoryName($full)
    if (-not [IO.Directory]::Exists($folder)) { throw 'The destination folder does not exist.' }
    $temp = Join-Path $folder ('.program-starter-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temp,(ConvertTo-Json -InputObject $validated -Depth 12),(New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($full)) {
            $backup = $temp + '.bak'
            [IO.File]::Replace($temp,$full,$backup)
            try { [IO.File]::Delete($backup) } catch {}
        }
        else { [IO.File]::Move($temp,$full) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function New-ImportBackup {
    if (-not [IO.File]::Exists($script:ConfigPath)) { return '' }
    $backup = $script:ConfigPath + '.pre-import-' + [datetime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8) + '.bak'
    [IO.File]::Copy($script:ConfigPath,$backup,$false)
    return $backup
}
function Invoke-CheckOnly($spec) {
    # Read-only: this does not migrate or rewrite a configuration.
    $config = if (Test-Path -LiteralPath $script:ConfigPath -PathType Leaf) { Read-PortableConfig $script:ConfigPath } else { New-Config @() @() @() $false }
    $selection = Resolve-CommandSteps $config $spec
    $programs = @($selection.steps | ForEach-Object { $_.program })
    $snapshot = @()
    if ($programs.Count) {
        $names = @($programs | ForEach-Object { $_.process })
        $paths = @($programs | Where-Object { $_.processPath } | ForEach-Object { $_.process })
        $snapshot = @(Get-ProcessSnapshot -Names $names -PathNames $paths)
    }
    $rows = @(foreach ($program in $programs) {
        [pscustomobject]@{ id=$program.id; name=$program.name; process=($program.process+'.exe'); status=(Get-ProgramStatus $program $snapshot) }
    })
    $notRunning = @($rows | Where-Object { $_.status -ne 'Running' }).Count
    $report = [pscustomobject]@{ scope=$selection.label; total=$rows.Count; running=($rows.Count-$notRunning); notRunningOrUncertain=$notRunning; programs=$rows }
    if ($spec.asJson) { Write-Output (ConvertTo-Json -InputObject $report -Depth 5) }
    else {
        Write-Host "$($report.scope): $($report.running)/$($report.total) running."
        $rows | Select-Object name,process,status | Format-Table -AutoSize | Out-Host
    }
    if ($notRunning) { $script:CheckExitCode=2 } else { $script:CheckExitCode=0 }
}
function New-MailboxRequest($spec) {
    return [pscustomobject]@{
        version=1; id=[guid]::NewGuid().ToString('N'); createdUtcTicks=[string]([datetime]::UtcNow.Ticks)
        action=$spec.action; scope=$spec.scope; target=[string]$spec.target
    }
}
function Confirm-MailboxRequest($request,[string]$expectedId,[datetime]$now) {
    if ($null -eq $request -or $request.version -ne 1 -or $request.id -cne $expectedId -or $expectedId -notmatch '^[0-9a-f]{32}$') { throw 'Invalid command request.' }
    $ticks = 0L
    if (-not [long]::TryParse([string]$request.createdUtcTicks,[ref]$ticks)) { throw 'Invalid command timestamp.' }
    $when = [datetime]::new($ticks,[DateTimeKind]::Utc)
    $age = ($now.ToUniversalTime()-$when).TotalSeconds
    if ($age -gt 20 -or $age -lt -5) { throw 'Command request expired.' }
    if ($request.action -notin @('open','hidden','run','restart-exit') -or $request.scope -notin @('all','group','profile-id','profile-name')) { throw 'Unsupported command request.' }
    if ($request.action -ne 'run' -and ($request.scope -ne 'all' -or $request.target)) { throw 'Unexpected request scope.' }
    if ($request.scope -ne 'all' -and (-not $request.target -or ([string]$request.target).Length -gt 1000)) { throw 'Invalid command target.' }
    return [pscustomobject]@{ action=[string]$request.action; scope=[string]$request.scope; target=[string]$request.target }
}
function Write-MailboxJson([string]$path,$data) {
    $tmp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject $data -Depth 5 -Compress),(New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($tmp,$path)
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
function Send-MailboxCommand($spec) {
    [void][IO.Directory]::CreateDirectory($script:MailboxDir)
    $request = New-MailboxRequest $spec
    $requestPath = Join-Path $script:MailboxDir "request-$($request.id).json"
    $responsePath = Join-Path $script:MailboxDir "response-$($request.id).json"
    Write-MailboxJson $requestPath $request
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    while ($stopwatch.Elapsed.TotalSeconds -lt 20) {
        if ([IO.File]::Exists($responsePath)) {
            try {
                $response = Get-Content -LiteralPath $responsePath -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($response.id -cne $request.id -or $response.accepted -isnot [bool]) { throw 'Invalid command response.' }
                return $response
            } finally { [IO.File]::Delete($responsePath) }
        }
        Start-Sleep -Milliseconds 150
    }
    # Cancel any unclaimed request. If it was claimed near the timeout, do
    # not retry blindly; the resident instance may have accepted it.
    try { [IO.File]::Delete($requestPath) } catch {}
    throw 'No response from the existing Program Starter instance. Check its window/tray before retrying.'
}
function Clear-OldMailboxFiles {
    if (-not (Test-Path -LiteralPath $script:MailboxDir -PathType Container)) { return }
    $cutoff = [datetime]::UtcNow.AddHours(-1)
    foreach ($file in @(Get-ChildItem -LiteralPath $script:MailboxDir -File -ErrorAction SilentlyContinue)) {
        if ($file.Name -match '^(request|response|processing)-[0-9a-f]{32}\.json(\.[0-9a-f]{32}\.tmp)?$' -and $file.LastWriteTimeUtc -lt $cutoff) {
            try { [IO.File]::Delete($file.FullName) } catch {}
        }
    }
}
function Get-ShortcutArguments([string]$scriptPath,[string]$profileId='') {
    if ($scriptPath.Contains('"') -or $profileId -match '[\x00-\x1F"]' -or $profileId.EndsWith('\')) {
        throw 'A shortcut argument contains unsupported characters.'
    }
    $argsText = '-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "' + $scriptPath + '" -StartHidden'
    if ($profileId) { $argsText += ' -ProfileId "' + $profileId + '"' }
    return $argsText
}
function New-ProgramStarterShortcut([string]$linkPath,[string]$profileId='') {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $null
    try {
        $shortcut = $shell.CreateShortcut($linkPath)
        $shortcut.TargetPath = Join-Path $PSHOME 'powershell.exe'
        $shortcut.Arguments = Get-ShortcutArguments $script:MainScriptPath $profileId
        $shortcut.WorkingDirectory = $PSScriptRoot
        $shortcut.Description = if ($profileId) { 'Run a Window Program Starter launch profile' } else { 'Start Window Program Starter in the system tray' }
        $shortcut.IconLocation = (Join-Path $PSHOME 'powershell.exe') + ',0'
        $shortcut.WindowStyle = 7
        $shortcut.Save()
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
    }
}
function Test-OwnStartupShortcut([string]$path) {
    if (-not [IO.File]::Exists($path)) { return $false }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $null
    try {
        $shortcut = $shell.CreateShortcut($path)
        return ($shortcut.Description -eq 'Start Window Program Starter in the system tray' -and
            [IO.Path]::GetFileName($shortcut.TargetPath) -ieq 'powershell.exe' -and
            $shortcut.Arguments -match '(?i)-File\s+"[^"]*\\ProgramStarter\.ps1"\s+-StartHidden\s*$')
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)
    }
}
function Get-StartupShortcutPath {
    $folder = [Environment]::GetFolderPath('Startup')
    if (-not $folder) { throw 'Your Windows Startup folder is unavailable.' }
    return (Join-Path $folder 'Window Program Starter - Login.lnk')
}
function Get-SafeShortcutName([string]$name) {
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace([string]$c,'_') }
    $name = ($name -replace '[\x00-\x1F]','_').Trim().TrimEnd('.')
    if ($name.Length -gt 100) { $name=$name.Substring(0,100).TrimEnd('.') }
    if (-not $name) { $name='Profile' }
    return ('Program Starter - '+$name)
}
