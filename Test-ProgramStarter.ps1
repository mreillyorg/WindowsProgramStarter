#requires -Version 5.1
# Runs configuration/detection tests in an isolated temporary directory.
# Does not read or change your real settings or launch any applications.
$ErrorActionPreference = 'Stop'
function Normalize-ProcessName([string]$name) {
    $name = $name.Trim()
    if ($name.EndsWith('.exe',[StringComparison]::OrdinalIgnoreCase)) { return $name.Substring(0,$name.Length-4) }
    return $name
}
function Expand-PathValue([string]$value) { return [Environment]::ExpandEnvironmentVariables($value.Trim()) }
. (Join-Path $PSScriptRoot 'ProgramStarter.Core.ps1')
$script:Pending = @{}
$script:ConfigDir = Join-Path ([IO.Path]::GetTempPath()) ('ProgramStarter-test-' + [guid]::NewGuid())
$script:ConfigPath = Join-Path $script:ConfigDir 'programs.json'
$script:Migrated = $false
$script:Passed = 0
function Assert-Equal($actual,$expected,[string]$description) {
    if ($actual -cne $expected) { throw "FAIL: $description (got '$actual', expected '$expected')" }
    $script:Passed++
    Write-Host "PASS: $description" -ForegroundColor Green
}
function Assert-Rejected([scriptblock]$action,[string]$description) {
    $rejected = $false
    try { & $action | Out-Null } catch { $rejected = $true }
    Assert-Equal $rejected $true $description
}
try {
    foreach ($file in @('ProgramStarter.ps1','ProgramStarter.Core.ps1','Test-ProgramStarter.ps1')) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$tokens,[ref]$errors)
        Assert-Equal $errors.Count 0 "PowerShell syntax: $file"
    }
    [void][IO.Directory]::CreateDirectory($script:ConfigDir)
    $legacy = '{"version":1,"programs":[{"id":"a","name":"App A","process":"demo.exe","starter":"C:\\Tools\\LaunchA.cmd","arguments":"--test","workingDirectory":"C:\\Tools"},{"id":"b","name":"App B","process":"demo","starter":"C:\\B\\demo.exe","arguments":"","workingDirectory":""}]}'
    [IO.File]::WriteAllText($script:ConfigPath,$legacy)
    $cfg = Load-Config
    Assert-Equal $script:Migrated $true 'Migration triggered'
    Assert-Equal $cfg.version 2 'Migrated version'
    Assert-Equal $cfg.programs.Count 2 'All v1 entries retained'
    Assert-Equal $cfg.programs[0].id 'a' 'Original ID retained'
    Assert-Equal $cfg.programs[0].process 'demo' 'Filename normalized'
    Assert-Equal $cfg.programs[0].arguments '--test' 'Arguments retained'
    Assert-Equal $cfg.programs[0].workingDirectory 'C:\Tools' 'Working directory retained'
    Assert-Equal $cfg.programs[0].starter 'C:\Tools\LaunchA.cmd' 'Starter retained'
    Assert-Equal $cfg.programs[0].processPath '' 'Migration retains name-only detection'
    Assert-Equal $cfg.groups.Count 0 'No group assignments assumed during migration'
    Assert-Equal $cfg.profiles.Count 0 'No profiles created automatically'
    Assert-Equal $cfg.settings.trayMode $false 'Tray mode initially disabled'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath + '.v1.bak')) $legacy 'Exact original v1 backup'
    $cfg = Load-Config
    $cfg.programs[0].processPath = 'C:\A\demo.exe'
    $cfg.programs[1].processPath = 'C:\B\demo.exe'
    $cfg.groups = @(
        [pscustomobject]@{id='g1';name='Work';members=@('a','b')},
        [pscustomobject]@{id='g2';name='Personal';members=@('a')}
    )
    $cfg.profiles = @(
        [pscustomobject]@{id='p1';name='First';steps=@([pscustomobject]@{programId='a';delaySeconds=0},[pscustomobject]@{programId='b';delaySeconds=7})},
        [pscustomobject]@{id='p2';name='Second';steps=@([pscustomobject]@{programId='b';delaySeconds=3},[pscustomobject]@{programId='a';delaySeconds=12})}
    )
    $cfg.settings.trayMode = $true
    Save-Config $cfg
    $cfg = Load-Config
    Assert-Equal $cfg.groups.Count 2 'Multiple groups persist'
    Assert-Equal $cfg.groups[1].members[0] 'a' 'Same app in independent groups'
    Assert-Equal $cfg.profiles.Count 2 'Multiple profiles persist'
    Assert-Equal $cfg.profiles[0].steps[0].programId 'a' 'Profile 1 order preserved'
    Assert-Equal $cfg.profiles[1].steps[0].programId 'b' 'Profile 2 order independent'
    Assert-Equal $cfg.profiles[1].steps[1].delaySeconds 12 'Profile-specific delay preserved'
    Assert-Equal $cfg.settings.trayMode $true 'Tray setting persisted'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath + '.v1.bak')) $legacy 'Migration backup not overwritten'
    $snapshot = @([pscustomobject]@{name='demo';path='c:\a\demo.exe'})
    Assert-Equal (Get-ProgramStatus $cfg.programs[0] $snapshot) 'Running' 'Case-insensitive exact path'
    Assert-Equal (Get-ProgramStatus $cfg.programs[1] $snapshot) 'Not running' 'Same filename, wrong path is not a match'
    $snapshot += [pscustomobject]@{name='demo';path=''}
    Assert-Equal (Get-ProgramStatus $cfg.programs[1] $snapshot) 'Path unknown' 'Inaccessible same-name executable treated conservatively'
    Assert-Equal (Get-ProgramStatus $cfg.programs[0] $snapshot) 'Running' 'Known path match takes priority'
    $script:Pending[(Get-DetectionKey $cfg.programs[1])] = [datetime]::Now.AddSeconds(20)
    Assert-Equal (Get-ProgramStatus $cfg.programs[1] @()) 'Starting' 'Pending launch cooldown'
    Assert-Equal (Get-ProgramStatus $cfg.programs[0] @()) 'Not running' 'Cooldown isolated by executable path'
    $nameOnly = [pscustomobject]@{process='demo';processPath=''}
    Assert-Equal (Get-ProgramStatus $nameOnly @()) 'Starting' 'Filename-only detection overlaps exact-path cooldown'
    $script:Pending[(Get-DetectionKey $cfg.programs[1])] = [datetime]::Now.AddSeconds(-1)
    Assert-Equal (Get-ProgramStatus $cfg.programs[1] @()) 'Not running' 'Cooldown expiry'
    $cfg.programs[0].processPath = ''
    Assert-Equal (Get-ProgramStatus $cfg.programs[0] $snapshot) 'Running' 'Filename-only detection still works'
    $pruned = Remove-DanglingMemberships @($cfg.programs[1]) $cfg.groups $cfg.profiles
    Assert-Equal $pruned.groups[0].members.Count 1 'Deleting an app removes its group memberships'
    Assert-Equal $pruned.groups[1].members.Count 0 'Empty groups are retained'
    Assert-Equal $pruned.profiles[0].steps[0].programId 'b' 'Deleting an app removes its profile steps'
    Assert-Equal $pruned.profiles[0].steps[0].delaySeconds 7 'Remaining profile delay retained'
    $cfg.profiles[0].steps[0].delaySeconds = -1
    Assert-Rejected { Save-Config $cfg } 'Invalid negative delay rejected'
    $cfg = Load-Config
    Assert-Equal $cfg.profiles[0].steps[0].delaySeconds 0 'Invalid write left persisted config intact'
    $cfg.version = 99
    Assert-Rejected { Convert-Config $cfg } 'Unknown newer config version rejected'
    $empty = New-Config @() @() @() $false
    Save-Config $empty
    $empty = Load-Config
    Assert-Equal $empty.programs.Count 0 'Empty configuration round-trip'
    # Simulate reentry while a launch request is still executing. Import only
    # the real queue wrapper, never the GUI or an actual program launch.
    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'ProgramStarter.ps1'),[ref]$tokens,[ref]$parseErrors)
    $wrapper = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-Queue' },$true)
    . ([scriptblock]::Create($wrapper.Extent.Text))
    $script:QueueTickActive = $false
    $script:Queue = @{ cancelRequested = $false }
    $script:Form = [pscustomobject]@{ IsDisposed = $false }
    $script:QueueTimer = [pscustomobject]@{ Starts = 0; Stops = 0 }
    $script:QueueTimer | Add-Member -MemberType ScriptMethod -Name Start -Value { $this.Starts++ }
    $script:QueueTimer | Add-Member -MemberType ScriptMethod -Name Stop -Value { $this.Stops++ }
    $script:StepCalls = 0
    function Invoke-QueueStep {
        $script:StepCalls++
        # Model a nested timer callback during ShellExecute.
        if ($script:StepCalls -eq 1) { Update-Queue }
    }
    Update-Queue
    Assert-Equal $script:StepCalls 1 'Nested queue tick does not dispatch a duplicate launch'
    Assert-Equal $script:QueueTimer.Stops 1 'Queue timer stopped during dispatch'
    Assert-Equal $script:QueueTimer.Starts 1 'Queue timer restarted only after dispatch'
    Assert-Equal $script:QueueTickActive $false 'Reentry guard released after dispatch'
    $script:Queue = $null
    Update-Queue
    Assert-Equal $script:StepCalls 1 'Stale tick after queue completion ignored'

    # A fake process whose executable path getter records when it is queried.
    $script:PathReads = 0
    $script:MockProcess = [pscustomobject]@{ ProcessName = 'demo' }
    $script:MockProcess | Add-Member -MemberType ScriptProperty -Name Path -Value {
        $script:PathReads++
        return 'C:\A\demo.exe'
    }
    function Get-SessionProcesses { return $script:MockProcess }
    $snapshot = @(Get-ProcessSnapshot -Names @('demo'))
    Assert-Equal $snapshot.Count 1 'Filename-only snapshot includes matching process'
    Assert-Equal $script:PathReads 0 'Filename-only monitoring never accesses executable path'
    $snapshot = @(Get-ProcessSnapshot -Names @('demo') -PathNames @('demo'))
    Assert-Equal $script:PathReads 1 'Path-based monitoring reads executable path'
    Assert-Equal $snapshot[0].path 'C:\A\demo.exe' 'Path-based snapshot preserves executable path'
    $snapshot = @(Get-ProcessSnapshot -AllPaths)
    Assert-Equal $script:PathReads 2 'Discovery reads executable path'

    Write-Host "`nAll $script:Passed checks passed." -ForegroundColor Green
} finally {
    if (Test-Path -LiteralPath $script:ConfigDir) { Remove-Item -LiteralPath $script:ConfigDir -Recurse -Force }
}
