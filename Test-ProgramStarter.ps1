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
. (Join-Path $PSScriptRoot 'ProgramStarter.Lifecycle.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Launch.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Core.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.UI.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Automation.ps1')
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
    foreach ($file in @('ProgramStarter.ps1','ProgramStarter.Core.ps1','ProgramStarter.Launch.ps1','ProgramStarter.Lifecycle.ps1','ProgramStarter.UI.ps1','ProgramStarter.Automation.ps1','Test-ProgramStarter.ps1')) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $file),[ref]$tokens,[ref]$errors)
        Assert-Equal $errors.Count 0 "PowerShell syntax: $file"
    }
    [void][IO.Directory]::CreateDirectory($script:ConfigDir)
    $legacy = '{"version":1,"programs":[{"id":"a","name":"App A","process":"demo.exe","starter":"C:\\Tools\\LaunchA.cmd","arguments":"--test","workingDirectory":"C:\\Tools"},{"id":"b","name":"App B","process":"demo","starter":"C:\\B\\demo.exe","arguments":"","workingDirectory":""}]}'
    [IO.File]::WriteAllText($script:ConfigPath,$legacy)
    $cfg = Load-Config
    Assert-Equal $script:Migrated $true 'Migration triggered'
    Assert-Equal $cfg.version 4 'Migrated version'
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

    # UI settings are separate from the application's configuration file.
    $script:UiPath = Join-Path $script:ConfigDir 'ui.json'
    $script:Ui = New-UiPreferences
    Assert-Equal $script:Ui.columns['uptime'].visible $false 'Uptime inspection opt-in'
    Assert-Equal $script:Ui.columns['memory'].visible $false 'Memory inspection opt-in'
    $script:Ui.theme='Dark'
    $script:Ui.columns['process'].width=222
    $script:Ui.columns['memory'].visible=$true
    $script:Ui.sortKey='memory'
    $script:Ui.descending=$true
    $script:Ui.groupByStatus=$true
    $script:Ui.window=@{ x=20;y=40;width=900;height=650;maximized=$true }
    $originalConfig=[IO.File]::ReadAllText($script:ConfigPath)
    Save-UiPreferences
    $restored = Read-UiPreferences
    Assert-Equal $restored.theme 'Dark' 'Theme preference persisted'
    Assert-Equal $restored.columns['process'].width 222 'Column width persisted'
    Assert-Equal $restored.columns['memory'].visible $true 'Column visibility persisted'
    Assert-Equal $restored.sortKey 'memory' 'Sort column persisted'
    Assert-Equal $restored.descending $true 'Sort direction persisted'
    Assert-Equal $restored.groupByStatus $true 'Status grouping persisted'
    Assert-Equal $restored.window.width 900 'Window size persisted'
    Assert-Equal $restored.window.maximized $true 'Maximized state persisted'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath)) $originalConfig 'UI settings do not rewrite program configuration'
    $bad = ConvertTo-UiPreferences ([pscustomobject]@{
        version=1;theme='Unknown';sortKey='path';columns=@{
            name=@{visible=$false;width=-1};status=@{visible=$false;width=99999};path=@{visible=$false;width=100}
        }
    })
    Assert-Equal $bad.theme 'System' 'Invalid theme falls back'
    Assert-Equal $bad.columns['name'].visible $true 'Program column remains visible'
    Assert-Equal $bad.columns['status'].visible $true 'Status column remains visible'
    Assert-Equal $bad.columns['status'].width 110 'Invalid column width falls back'
    Assert-Equal $bad.sortKey 'name' 'Hidden sort column falls back'

    $rowA = [pscustomobject]@{ id='a';name='Zulu';status='Running';process='demo.exe';path='C:\A\demo.exe';starter='C:\A\start.cmd';groups='Work';profiles='Morning';uptime=100;memory=200 }
    $rowB = [pscustomobject]@{ id='b';name='Alpha';status='Not running';process='other.exe';path='Filename only';starter='C:\B\start.cmd';groups='Gaming';profiles='Evening';uptime=9;memory=10 }
    $rowC = [pscustomobject]@{ id='c';name='Beta';status='Path unknown';process='demo.exe';path='C:\C\demo.exe';starter='C:\C\start.cmd';groups='Work';profiles='Evening';uptime=$null;memory=$null }
    $rows = @($rowA,$rowB,$rowC)
    Assert-Equal (Test-ViewMatch $rowA 'DEMO work' 'Running') $true 'Search matches across fields case-insensitively'
    Assert-Equal (Test-ViewMatch $rowA 'evening' 'All statuses') $false 'Search excludes nonmatching profile'
    Assert-Equal (Test-ViewMatch $rowC '' 'Uncertain') $true 'Uncertain status filter includes path unknown'
    Assert-Equal (Test-ViewMatch $rowA '' 'Not running') $false 'Status filter excludes running app'
    $sorted = @(Get-OrderedRows $rows 'name' $false)
    Assert-Equal $sorted[0].id 'b' 'Name sorting ascending'
    $sorted = @(Get-OrderedRows $rows 'uptime' $true)
    Assert-Equal $sorted[0].id 'a' 'Uptime sorts numerically descending'
    Assert-Equal $sorted[2].id 'c' 'Unavailable metric sorts last descending'
    Assert-Equal (Format-Uptime 3661) '1h 1m' 'Uptime formatting'
    Assert-Equal $rows[0].id 'a' 'Sorting does not mutate original ordering'

    # Verify optional metric getters are not touched by launch-time snapshots.
    $script:UptimeReads=0; $script:MemoryReads=0
    $script:MockProcess | Add-Member -MemberType ScriptProperty -Name StartTime -Value {
        $script:UptimeReads++; return [datetime]::Now.AddMinutes(-5)
    }
    $script:MockProcess | Add-Member -MemberType ScriptProperty -Name WorkingSet64 -Value {
        $script:MemoryReads++; return 64MB
    }
    $snapshot = @(Get-ProcessSnapshot -Names @('demo'))
    Assert-Equal $script:UptimeReads 0 'Default snapshots do not inspect start time'
    Assert-Equal $script:MemoryReads 0 'Default snapshots do not inspect memory'
    $snapshot = @(Get-ProcessSnapshot -Names @('demo') -IncludeUptime -IncludeMemory)
    Assert-Equal $script:UptimeReads 1 'Uptime collected only when requested'
    Assert-Equal $script:MemoryReads 1 'Memory collected only when requested'
    $metrics = Get-ProgramMetrics ([pscustomobject]@{process='demo';processPath=''}) $snapshot
    Assert-Equal ($metrics.uptime -ge 299 -and $metrics.uptime -le 305) $true 'Uptime from matching process'
    Assert-Equal $metrics.memory 64MB 'Working set from matching process'

    # Automation requests resolve only configured apps, in profile order.
    $fixture = Convert-Config ($legacy | ConvertFrom-Json)
    $fixture.programs[1].process='notfound'
    $fixture.groups=@([pscustomobject]@{id='g1';name='Work';members=@('b')})
    $fixture.profiles=@([pscustomobject]@{id='p1';name='Morning Work';steps=@(
        [pscustomobject]@{programId='b';delaySeconds=4},
        [pscustomobject]@{programId='a';delaySeconds=11}
    )})
    $spec = New-CommandSpec 'Morning Work' '' '' $false $false $true $false
    Assert-Equal $spec.action 'run' 'Profile CLI implies a launch request'
    $selection = Resolve-CommandSteps $fixture $spec
    Assert-Equal $selection.steps[0].program.id 'b' 'CLI profile respects startup order'
    Assert-Equal $selection.steps[1].delaySeconds 11 'CLI profile preserves delay'
    $byId = New-CommandSpec '' 'p1' '' $false $false $true $false
    Assert-Equal (Resolve-CommandSteps $fixture $byId).label 'Morning Work' 'Stable profile ID resolves'
    $groupSpec = New-CommandSpec '' '' 'work' $true $false $false $false
    Assert-Equal (Resolve-CommandSteps $fixture $groupSpec).steps.Count 1 'Group CLI resolves only group members'
    Assert-Equal (Resolve-CommandSteps $fixture $groupSpec).steps[0].program.id 'b' 'Group matching case insensitive'
    Assert-Rejected { New-CommandSpec 'Morning Work' '' 'Work' $true $false $false $false } 'Conflicting selectors rejected'
    Assert-Rejected { New-CommandSpec '' '' 'Work' $false $false $false $false } 'Group without run/check rejected'
    Assert-Rejected { New-CommandSpec '' '' '' $true $true $false $false } 'Check-only plus launch rejected'
    Assert-Rejected { New-CommandSpec '' '' '' $false $false $false $true } 'JSON requires check-only'
    $missing = New-CommandSpec 'Missing Profile' '' '' $false $false $false $false
    Assert-Rejected { Resolve-CommandSteps $fixture $missing } 'Unknown profile rejected'

    # Portable JSON and pre-import backup, all inside test temp directory.
    $portable = Join-Path $script:ConfigDir 'portable.json'
    Export-PortableConfig $fixture $portable
    $roundtrip = Read-PortableConfig $portable
    Assert-Equal $roundtrip.programs.Count 2 'Export/import preserves app entries'
    Assert-Equal $roundtrip.profiles[0].steps[1].delaySeconds 11 'Export/import preserves profile delays'
    Export-PortableConfig $fixture $portable
    Assert-Equal (Read-PortableConfig $portable).groups[0].members[0] 'b' 'Export can safely replace a chosen file'
    Save-Config $fixture
    $beforeImport = [IO.File]::ReadAllText($script:ConfigPath)
    $preImport = New-ImportBackup
    Assert-Equal ([IO.File]::ReadAllText($preImport)) $beforeImport 'Pre-import backup byte-for-byte'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath)) $beforeImport 'Backup does not modify active config'
    $check = New-CommandSpec '' '' '' $false $true $false $true
    $report = Invoke-CheckOnly $check | ConvertFrom-Json
    Assert-Equal $report.total 2 'Check-only reports selected programs'
    Assert-Equal $report.running 1 'Check-only matches the simulated running process'
    Assert-Equal $script:CheckExitCode 2 'Check-only nonzero status for missing app'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath)) $beforeImport 'Check-only does not write config'
    Assert-Equal (Get-ShortcutArguments 'C:\Program Files\ProgramStarter\ProgramStarter.ps1' 'p1') '-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "C:\Program Files\ProgramStarter\ProgramStarter.ps1" -StartHidden -ProfileId "p1"' 'Shortcut uses quoted script path and stable profile ID'

    # Exercise the real receiver without a GUI or running any processes.
    $receiver = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Receive-AutomationCommand' },$true)
    . ([scriptblock]::Create($receiver.Extent.Text))
    $script:MailboxDir = Join-Path $script:ConfigDir 'mailbox'
    [void][IO.Directory]::CreateDirectory($script:MailboxDir)
    $script:Programs=@($fixture.programs); $script:Groups=@($fixture.groups); $script:Profiles=@($fixture.profiles)
    $script:TrayMode=$false; $script:Busy=$false; $script:DialogOpen=$false; $script:MailboxActive=$false; $script:QueueTickActive=$false
    $script:DispatchCount=0; $script:DispatchAcknowledged=$false
    function Invoke-AutomationCommand($command,$resolved) {
        $script:DispatchCount++
        $script:DispatchAcknowledged = [IO.File]::Exists($script:ExpectedResponse)
        $script:DispatchedFirst = $resolved.steps[0].program.id
    }
    function Report-AutomationError([string]$message) { $script:ReportedAutomationError=$message }
    $request=New-MailboxRequest $spec
    $requestPath=Join-Path $script:MailboxDir "request-$($request.id).json"
    $script:ExpectedResponse=Join-Path $script:MailboxDir "response-$($request.id).json"
    Write-MailboxJson $requestPath $request
    Receive-AutomationCommand
    $response=Get-Content -LiteralPath $script:ExpectedResponse -Raw | ConvertFrom-Json
    Assert-Equal $response.accepted $true 'Resident instance accepts validated request'
    Assert-Equal $script:DispatchCount 1 'Request dispatched exactly once'
    Assert-Equal $script:DispatchAcknowledged $true 'Acknowledgement written before dispatch'
    Assert-Equal $script:DispatchedFirst 'b' 'Receiver preserves profile order'
    Receive-AutomationCommand
    Assert-Equal $script:DispatchCount 1 'Claimed request cannot be dispatched twice'

    $request=New-MailboxRequest $spec
    $requestPath=Join-Path $script:MailboxDir "request-$($request.id).json"
    $responsePath=Join-Path $script:MailboxDir "response-$($request.id).json"
    Write-MailboxJson $requestPath $request
    $script:QueueTickActive=$true
    Receive-AutomationCommand
    Assert-Equal ([IO.File]::Exists($requestPath)) $true 'Mailbox does not dispatch during UAC/active queue tick'
    $script:QueueTickActive=$false; $script:Busy=$true
    Receive-AutomationCommand
    $response=Get-Content -LiteralPath $responsePath -Raw | ConvertFrom-Json
    Assert-Equal $response.accepted $false 'Busy resident instance rejects competing launch'
    Assert-Equal $script:DispatchCount 1 'Busy rejection never dispatches'

    $script:Busy=$false
    $expired=New-MailboxRequest $spec
    $expired.createdUtcTicks=[string]([datetime]::UtcNow.AddMinutes(-1).Ticks)
    Assert-Rejected { Confirm-MailboxRequest $expired $expired.id ([datetime]::UtcNow) } 'Expired command cannot replay'
    $badRequest=New-MailboxRequest $spec
    $badRequest.action='execute-arbitrary'
    Assert-Rejected { Confirm-MailboxRequest $badRequest $badRequest.id ([datetime]::UtcNow) } 'Unsupported mailbox operation rejected'

    # v2 -> v4 migration and launch policies; preserve membership and profile data.
    $v2 = $fixture | Select-Object *
    $v2.version=2
    $v2.programs=@($fixture.programs | Select-Object * -ExcludeProperty launchPolicy)
    $v2Json=ConvertTo-Json -InputObject $v2 -Depth 12
    [IO.File]::WriteAllText($script:ConfigPath,$v2Json)
    $migrated=Load-Config
    Assert-Equal $migrated.version 4 'Version 2 migrated to schema 4'
    Assert-Equal $script:MigratedFrom 2 'Migration identifies version 2'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath + '.v2.bak')) $v2Json 'Exact original version 2 backup'
    Assert-Equal $migrated.profiles[0].steps[1].delaySeconds 11 'Migration retains profile-specific delay'
    Assert-Equal $migrated.programs[0].launchPolicy.startupGraceSeconds 60 'Default UAC grace preserved'
    Assert-Equal $migrated.programs[0].launchPolicy.waitForReadiness $false 'Readiness wait is opt-in'
    $a=$migrated.programs[0]; $b=$migrated.programs[1]
    $a.launchPolicy.dependencies=@('b')
    $a.launchPolicy.startupGraceSeconds=120
    $b.launchPolicy.readinessMode='Tcp'; $b.launchPolicy.readinessTarget='8080'
    Save-Config $migrated
    $migrated=Load-Config
    $a=$migrated.programs[0]; $b=$migrated.programs[1]
    Assert-Equal $a.launchPolicy.dependencies[0] 'b' 'Dependency saved by stable ID'
    Assert-Equal $a.launchPolicy.startupGraceSeconds 120 'Custom startup grace round-trip'
    Assert-Equal $b.launchPolicy.readinessTarget '8080' 'TCP readiness target saved'
    Export-PortableConfig $migrated $portable
    Assert-Equal (Read-PortableConfig $portable).programs[0].launchPolicy.dependencies[0] 'b' 'Portable file includes dependencies'
    $b.launchPolicy.dependencies=@('a')
    Assert-Rejected { Save-Config $migrated } 'Dependency cycle rejected'
    $b.launchPolicy.dependencies=@('b')
    Assert-Rejected { Save-Config $migrated } 'Self dependency rejected'
    $b.launchPolicy.dependencies=@('missing')
    Assert-Rejected { Save-Config $migrated } 'Unknown dependency rejected'
    $b.launchPolicy.dependencies=@()
    $b.launchPolicy.readinessTarget='65536'
    Assert-Rejected { Save-Config $migrated } 'Invalid TCP port rejected'
    $b.launchPolicy.readinessTarget='8080'
    $pruned=@(Remove-DanglingDependencies @($a))
    Assert-Equal $pruned[0].launchPolicy.dependencies.Count 0 'Deleting a prerequisite removes reference'
    Assert-Equal $a.launchPolicy.dependencies.Count 1 'Pruning does not mutate live policy'

    # Opt-in window handle detection and exact-path correctness.
    $script:WindowReads=0
    $script:MockProcess | Add-Member -MemberType ScriptProperty -Name MainWindowHandle -Value {
        $script:WindowReads++; return [IntPtr]1
    }
    $snapshot=@(Get-ProcessSnapshot -Names @('demo'))
    Assert-Equal $script:WindowReads 0 'Routine monitoring does not inspect window handles'
    $a.launchPolicy.readinessMode='Window'; $a.processPath='C:\A\demo.exe'
    Assert-Equal (Test-ProgramReady $a) $true 'Ready when exact process owns a main window'
    Assert-Equal $script:WindowReads 1 'Window handle inspected only during readiness check'
    $a.processPath='C:\B\demo.exe'
    Assert-Equal (Test-ProgramReady $a) $false 'Wrong executable path never satisfies readiness'
    $a.processPath=''

    # Exercise the actual queue state machine with mocked process status,
    # readiness, launch, logging and UI. Never start a real process.
    foreach ($name in @('Complete-QueueStep','Invoke-QueueStep','Get-ProgramById')) {
        $definition=$ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name },$true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    $script:Programs=@($a,$b)
    $script:Message=[pscustomobject]@{Text=''}
    $script:List=[pscustomobject]@{Items=@()}
    $script:CheckedIds=@{}
    $script:LaunchCount=0; $script:Ready=$false; $script:Events=@()
    function Start-Program($program) { $script:LaunchCount++ }
    function Get-LaunchProcessStatus($program) { return 'Not running' }
    function Test-ProgramReady($program) { return $script:Ready }
    function Write-LaunchLog($eventName,$program,$detail) { $script:Events+=@($eventName) }
    function Finish-Queue([bool]$cancelled) { $script:Finished=$true }
    function New-TestQueue($p) {
        $script:Finished=$false
        $script:Queue=@{steps=@([pscustomobject]@{program=$p;delaySeconds=0});label='Test';index=0;due=$null;phase='Gate';dependencyDeadline=$null;readinessDeadline=$null;cancelRequested=$false;started=0;skipped=0;errors=@()}
    }
    $a.launchPolicy.waitForReadiness=$true
    New-TestQueue $a
    Invoke-QueueStep
    Assert-Equal $script:LaunchCount 0 'Prerequisite blocks launch'
    $script:Queue.dependencyDeadline=[datetime]::UtcNow.AddSeconds(-1)
    Invoke-QueueStep
    Assert-Equal $script:Queue.skipped 1 'Dependency timeout skips application'
    Assert-Equal $script:Finished $true 'Queue advances after dependency timeout'
    New-TestQueue $a
    $script:Ready=$true
    Invoke-QueueStep
    Assert-Equal $script:LaunchCount 1 'Ready dependency permits one launch'
    Assert-Equal $script:Queue.phase 'Readiness' 'Queue enters readiness phase'
    $script:Ready=$false
    Invoke-QueueStep
    Invoke-QueueStep
    Assert-Equal $script:LaunchCount 1 'Repeated readiness checks never relaunch'
    $script:Queue.readinessDeadline=[datetime]::UtcNow.AddSeconds(-1)
    Invoke-QueueStep
    Assert-Equal $script:Queue.errors.Count 1 'Readiness timeout recorded'
    Assert-Equal $script:Finished $true 'Queue advances on readiness timeout'
    Assert-Equal ('READINESS_TIMEOUT' -in $script:Events) $true 'Timeout diagnostic recorded'
    New-TestQueue $a
    $script:Ready=$true
    Invoke-QueueStep
    Invoke-QueueStep
    Assert-Equal $script:Finished $true 'Readiness success advances queue'
    Assert-Equal $script:LaunchCount 2 'New explicit queue launches once'

    # Schema 3 migration retains launch policies and defaults to passive monitoring.
    $v3=Read-PortableConfig $portable
    $v3.version=3
    $v3.programs=@($v3.programs | Select-Object * -ExcludeProperty lifecyclePolicy)
    $v3Json=ConvertTo-Json -InputObject $v3 -Depth 12
    [IO.File]::WriteAllText($script:ConfigPath,$v3Json)
    $v4=Load-Config
    Assert-Equal $v4.version 4 'Schema 3 migration to schema 4'
    Assert-Equal ([IO.File]::ReadAllText($script:ConfigPath+'.v3.bak')) $v3Json 'Exact schema 3 migration backup'
    Assert-Equal $v4.programs[0].launchPolicy.startupGraceSeconds 120 'Launch policy preserved on migration'
    Assert-Equal $v4.programs[0].lifecyclePolicy.watchdog $false 'Watchdog opt-in by default'
    $v4.programs[0].lifecyclePolicy.watchdog=$true
    $v4.programs[0].lifecyclePolicy.protectFromStop=$true
    $v4.programs[0].lifecyclePolicy.stopTimeoutSeconds=45
    Save-Config $v4
    $v4=Load-Config
    Assert-Equal $v4.programs[0].lifecyclePolicy.stopTimeoutSeconds 45 'Lifecycle timeout persists'
    Assert-Equal $v4.programs[0].lifecyclePolicy.protectFromStop $true 'Stop protection persists'
    $v4.programs[0].lifecyclePolicy.stopTimeoutSeconds=0
    Assert-Rejected { Save-Config $v4 } 'Invalid stop timeout rejected'
    $v4=Load-Config

    $a=$v4.programs[0]; $b=$v4.programs[1]
    $a.processPath='C:\A\demo.exe'
    $a.lifecyclePolicy.protectFromStop=$false
    $b.process=$a.process; $b.processPath=''
    Assert-Equal (Test-OverlappingTarget $a $b) $true 'Filename-only alias overlaps exact path'
    $b.processPath='C:\B\demo.exe'
    Assert-Equal (Test-OverlappingTarget $a $b) $false 'Different verified paths do not overlap'
    $b.processPath=$a.processPath
    Assert-Equal (Test-OverlappingTarget $a $b) $true 'Identical verified paths overlap'
    $b.processPath='C:\B\demo.exe'
    $groups=@([pscustomobject]@{members=@($a.id)},[pscustomobject]@{members=@($a.id)})
    Assert-Equal (Test-SharedMembership $a $groups @()) $true 'Multi-group shared app detected'
    Assert-Equal (Get-StopProtection $a @($a,$b) $groups @() $true) 'Shared by multiple groups or launch profiles.' 'Bulk shutdown skips shared applications'
    $a.lifecyclePolicy.protectFromStop=$true
    Assert-Equal (Get-StopProtection $a @($a) @() @() $false) 'Protected by lifecycle policy.' 'Explicit protection blocks single stop'
    $a.lifecyclePolicy.protectFromStop=$false

    $now=[datetime]::UtcNow
    $watch=New-WatchdogState
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now) $false 'Never-observed program does not start automatically'
    Assert-Equal (Test-WatchdogTrigger $watch 'Running' $now) $false 'Observed running arms watchdog'
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now) $false 'First missing observation waits'
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now.AddSeconds(9)) $false 'Watchdog debounce'
    Assert-Equal (Test-WatchdogTrigger $watch 'Path unknown' $now.AddSeconds(10)) $false 'Uncertain process status never launches'
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now.AddSeconds(11)) $false 'Uncertain status resets debounce'
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now.AddSeconds(21)) $true 'Watchdog one attempt after sustained missing status'
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now.AddSeconds(100)) $false 'Failed watchdog launch is never retried blindly'
    $watch.armed=$true; $watch.attempts=@($now,$now,$now)
    Assert-Equal (Test-WatchdogTrigger $watch 'Not running' $now.AddSeconds(22)) $false 'Hourly cap prevents crash loops'
    Assert-Equal (Test-InstanceRestartAllowed $true $false @{} $now) $false 'Busy instance cannot restart'
    Assert-Equal (Test-InstanceRestartAllowed $false $true @{} $now) $false 'Open dialog prevents restart'
    Assert-Equal (Test-InstanceRestartAllowed $false $false @{target=$now.AddSeconds(60)} $now) $false 'Pending launch prevents restart'
    Assert-Equal (Test-InstanceRestartAllowed $false $false @{target=$now.AddSeconds(-1)} $now) $true 'Expired grace permits instance restart'
    $spec=[pscustomobject]@{action='restart-exit';scope='all';target=''}
    $request=New-MailboxRequest $spec
    Assert-Equal (Confirm-MailboxRequest $request $request.id $now.AddSeconds(1)).action 'restart-exit' 'Validated graceful exit command'
    $request.scope='profile-id'; $request.target='p1'
    Assert-Rejected { Confirm-MailboxRequest $request $request.id $now.AddSeconds(1) } 'Restart command cannot target profile or applications'

    # Exercise the actual restart receiver without exiting a real form.
    $script:Pending=@{}
    $script:Busy=$false; $script:DialogOpen=$false; $script:QueueTickActive=$false
    $script:ExitDispatches=0
    function Invoke-AutomationCommand($command,$resolved) {
        if ($command.action -eq 'restart-exit') {
            $script:ExitDispatches++
            $script:ExitAcknowledged=[IO.File]::Exists($script:ExpectedResponse)
        }
    }
    $request=New-MailboxRequest $spec
    $requestPath=Join-Path $script:MailboxDir "request-$($request.id).json"
    $script:ExpectedResponse=Join-Path $script:MailboxDir "response-$($request.id).json"
    Write-MailboxJson $requestPath $request
    Receive-AutomationCommand
    $response=Get-Content -LiteralPath $script:ExpectedResponse -Raw | ConvertFrom-Json
    Assert-Equal $response.accepted $true 'Idle instance accepts confirmed restart request'
    Assert-Equal $script:ExitDispatches 1 'Exit dispatched exactly once'
    Assert-Equal $script:ExitAcknowledged $true 'Restart acknowledgement precedes closure'
    $script:Pending['example']=[datetime]::Now.AddSeconds(60)
    $request=New-MailboxRequest $spec
    $requestPath=Join-Path $script:MailboxDir "request-$($request.id).json"
    $script:ExpectedResponse=Join-Path $script:MailboxDir "response-$($request.id).json"
    Write-MailboxJson $requestPath $request
    Receive-AutomationCommand
    $response=Get-Content -LiteralPath $script:ExpectedResponse -Raw | ConvertFrom-Json
    Assert-Equal $response.accepted $false 'Restart rejected during startup grace'
    Assert-Equal $script:ExitDispatches 1 'Rejected restart does not close instance'

    # Real graceful-stop queue, using simulated process status and close requests.
    $definition=$ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-StopQueue' },$true)
    . ([scriptblock]::Create($definition.Extent.Text))
    $script:CloseCount=0; $script:RestartCount=0; $script:StopStatus='Running'
    function Get-LaunchProcessStatus($program) { return $script:StopStatus }
    function Get-StopProtection($program,$programs,$groups,$profiles,[bool]$bulk) { return '' }
    function Request-GracefulProgramClose($program) { $script:CloseCount++ }
    function Finish-StopQueue([bool]$cancelled) { $script:FinishedStop=$script:StopQueue; $script:StopQueue=$null }
    function Begin-Queue($steps,$label) { $script:RestartCount++ }
    $script:ExitRequested=$false
    function New-TestStopQueue {
        $script:StopQueue=@{programs=@($a);label='Test';index=0;phase='Gate';deadline=$null;restart=$true;bulk=$false;cancelRequested=$false;stopped=0;skipped=0;errors=@()}
    }
    New-TestStopQueue
    Update-StopQueue
    Assert-Equal $script:CloseCount 1 'Graceful close dispatched once'
    Update-StopQueue
    Assert-Equal $script:CloseCount 1 'Waiting does not resend close signal'
    Assert-Equal $script:RestartCount 0 'Restart waits for verified process exit'
    $script:StopStatus='Not running'
    Update-StopQueue
    Assert-Equal $script:RestartCount 1 'Restart dispatched after confirmed exit'
    $script:StopStatus='Running'
    New-TestStopQueue
    Update-StopQueue
    $script:StopQueue.deadline=[datetime]::UtcNow.AddSeconds(-1)
    Update-StopQueue
    Assert-Equal $script:RestartCount 1 'Timeout never relaunches still-running process'
    Assert-Equal $script:FinishedStop.errors.Count 1 'Graceful close timeout recorded'

    # Real WinForms regression for the appearance/group ownership exception.
    # No application launches or visible form; only a disposable ListView.
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    foreach ($name in @('Set-ItemValues','Reset-StatusGroups','Sync-List')) {
        $definition=$ast.Find({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name},$true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    function Get-VisibleRows { return $script:ThemeFixture }
    function Get-AppIconKey($program) { return 'default' }
    function Update-ViewSummary {}
    $script:Form=New-Object Windows.Forms.Form
    $script:List=New-Object Windows.Forms.ListView
    $script:List.View='Details'
    $script:List.CheckBoxes=$true
    $script:List.Dock='Fill'
    $script:Form.Controls.Add($script:List)
    $script:Ui=New-UiPreferences
    $script:Ui.groupByStatus=$true
    $script:StatusGroups=@{}
    $script:RebuildingList=$false
    $script:CheckedIds=@{'fixture-battle'=$true}
    foreach ($d in @(Get-ColumnDefinitions)) { [void]$script:List.Columns.Add($d.title,$d.width) }
    $script:ThemeFixture=@(
        [pscustomobject]@{id='fixture-battle';name='Battle Net';status='Running';uptime=$null;memory=$null;process='battle.exe';groups='Gaming';profiles='Evening';path='C:\Test\battle.exe';starter='C:\Test\battle.exe';program=[pscustomobject]@{id='fixture-battle'}},
        [pscustomobject]@{id='fixture-other';name='Example';status='Not running';uptime=$null;memory=$null;process='example.exe';groups='';profiles='';path='';starter='';program=[pscustomobject]@{id='fixture-other'}}
    )
    try {
        $null=$script:Form.Handle
        $null=$script:List.Handle
        Sync-List -Force
        Assert-Equal $script:List.Items.Count 2 'Initial grouped list has two unique rows'
        $original=$script:List.Items[0]
        Sync-List
        Assert-Equal ([object]::ReferenceEquals($original,$script:List.Items[0])) $true 'Ordinary grouped refresh does not reparent a hosted item'
        foreach ($theme in @('Dark','Light','System','Dark','Light')) {
            $old=$script:List.Items[0]
            $script:Ui.theme=$theme
            Sync-List -Force -ThemeChanged
            Assert-Equal $script:List.Items.Count 2 "No duplicate rows after $theme appearance"
            Assert-Equal ([object]::ReferenceEquals($old,$script:List.Items[0])) $false "Fresh row after $theme appearance"
            Assert-Equal $script:List.Items[0].Group.Header 'Running' "Correct group after $theme appearance"
            Assert-Equal $script:List.Items[0].Checked $true "Checkmark survives $theme appearance"
        }
        $script:ThemeFixture[0].status='Starting'
        $old=$script:List.Items[0]
        Sync-List
        Assert-Equal $script:List.Items[0].Group.Header 'Starting' 'Status transition creates correct group'
        Assert-Equal ([object]::ReferenceEquals($old,$script:List.Items[0])) $false 'Status change replaces rather than reparents row'
        $script:Ui.groupByStatus=$false
        Sync-List -Force
        Assert-Equal ($null -eq $script:List.Items[0].Group) $true 'Grouping off leaves no stale group'
        Assert-Equal $script:List.Groups.Count 0 'Grouping off clears groups'
        $script:Ui.groupByStatus=$true
        Sync-List -Force
        Assert-Equal $script:List.Items[0].Group.Header 'Starting' 'Re-enable grouping without duplicate rows'
        Assert-Equal $script:List.Items.Count 2 'No duplicates after toggling grouping'
        Assert-Equal $script:List.Items[0].Checked $true 'Checkmark survives group rebuilds'
    } finally { $script:Form.Dispose() }

    Write-Host "`nAll $script:Passed checks passed." -ForegroundColor Green
} finally {
    if (Test-Path -LiteralPath $script:ConfigDir) { Remove-Item -LiteralPath $script:ConfigDir -Recurse -Force }
}
