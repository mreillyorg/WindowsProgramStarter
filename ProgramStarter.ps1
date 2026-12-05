#requires -Version 5.1
<#
Program Starter v2.4.1 - Windows PowerShell 5.1 / Windows 11
Run with Windows PowerShell in STA mode. No administrator rights required.
#>
[CmdletBinding()]
param(
    [Alias('Profile')][string]$ProfileName,
    [string]$ProfileId,
    [string]$Group,
    [switch]$RunMissing,
    [switch]$StartHidden,
    [switch]$CheckOnly,
    [switch]$AsJson,
    [switch]$RestartIfRunning
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:ConfigDir = Join-Path $env:LOCALAPPDATA 'ProgramStarter'
$script:ConfigPath = Join-Path $script:ConfigDir 'programs.json'
$script:UiPath = Join-Path $script:ConfigDir 'ui.json'
$script:RowsById = @{}
$script:FailedIconPaths = @{}
$script:IconResources = @()
$script:Dark = $false
$script:ApplyingColumns = $false
$script:UiReadWarning = ''
$script:LastWindowMaximized = $false
$script:Programs = @()
$script:Groups = @()
$script:Profiles = @()
$script:TrayMode = $false
$script:CheckedIds = @{}
$script:Queue = $null
$script:ExitRequested = $false
$script:RefreshingFilters = $false
$script:RebuildingList = $false
$script:Pending = @{}
$script:SessionId = (Get-Process -Id $PID).SessionId
$script:MainScriptPath = $PSCommandPath
$script:MailboxDir = Join-Path $script:ConfigDir ('ipc-session-' + $script:SessionId)
$script:MailboxActive = $false
$script:Busy = $false
$script:QueueTickActive = $false
$script:WatchdogStates = @{}
$script:WatchdogEnabled = $false
$script:StopQueue = $null

function Show-Error([string]$message) {
    $wasDialogOpen=$script:DialogOpen
    $script:DialogOpen=$true
    try { [void][System.Windows.Forms.MessageBox]::Show($message, 'Program Starter', 'OK', 'Error') }
    finally { $script:DialogOpen=$wasDialogOpen }
}
function Normalize-ProcessName([string]$name) {
    $name = $name.Trim()
    if ($name.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
        $name = $name.Substring(0, $name.Length - 4)
    }
    return $name
}
function Expand-PathValue([string]$value) {
    return [Environment]::ExpandEnvironmentVariables($value.Trim())
}
function Get-SessionProcesses {
    # Restrict detection to the Windows session running this utility.
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.SessionId -eq $script:SessionId } catch { $false }
    }
}
# Configuration and detection logic is kept separate from the GUI for testing.
. (Join-Path $PSScriptRoot 'ProgramStarter.Lifecycle.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Launch.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Core.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.UI.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.Automation.ps1')

try {
    $script:CommandSpec = New-CommandSpec $ProfileName $ProfileId $Group ([bool]$RunMissing) ([bool]$CheckOnly) ([bool]$StartHidden) ([bool]$AsJson)
    if ($CheckOnly -and $RestartIfRunning) { throw '-CheckOnly cannot be combined with -RestartIfRunning.' }
    if ($CheckOnly) { Invoke-CheckOnly $script:CommandSpec; exit $script:CheckExitCode }
} catch {
    Write-Error $_.Exception.Message -ErrorAction Continue
    exit 1
}

function New-Button([string]$label, [scriptblock]$handler) {
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $label
    $button.AutoSize = $true
    $button.AutoSizeMode = 'GrowAndShrink'
    $button.Padding = New-Object System.Windows.Forms.Padding(7,4,7,4)
    $button.Add_Click($handler)
    return $button
}
function New-Label([string]$label) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $label; $l.AutoSize = $true
    $l.Anchor = 'Left'
    return $l
}
function New-ListView {
    $v = New-Object System.Windows.Forms.ListView
    $v.Dock = 'Fill'; $v.View = 'Details'; $v.FullRowSelect = $true
    $v.GridLines = $true; $v.HideSelection = $false; $v.MultiSelect = $false
    return $v
}
function Show-ProcessPicker {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'Discover running processes'
    $dialog.Size = New-Object Drawing.Size(850,550)
    $dialog.MinimumSize = New-Object Drawing.Size(550,350)
    $dialog.StartPosition = 'CenterParent'
    $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(10)
    $layout.ColumnCount = 1; $layout.RowCount = 4
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    $dialog.Controls.Add($layout)
    $layout.Controls.Add((New-Label 'Choose a process in your current Windows session (search by name or path).'),0,0)
    $filter = New-Object Windows.Forms.TextBox; $filter.Dock = 'Top'
    $layout.Controls.Add($filter,0,1)
    $list = New-ListView
    [void]$list.Columns.Add('Process',190); [void]$list.Columns.Add('Instances',85)
    [void]$list.Columns.Add('Executable path (if accessible)',525)
    $layout.Controls.Add($list,0,2)
    $state = @{ rows = @(); selected = $null }
    $populate = {
        $list.BeginUpdate()
        try {
            $list.Items.Clear()
            foreach ($entry in $state.rows) {
                if ($filter.Text -and ($entry.name.IndexOf($filter.Text,[StringComparison]::OrdinalIgnoreCase) -lt 0) -and ($entry.path.IndexOf($filter.Text,[StringComparison]::OrdinalIgnoreCase) -lt 0)) { continue }
                $item = New-Object Windows.Forms.ListViewItem($entry.name + '.exe')
                [void]$item.SubItems.Add([string]$entry.count)
                [void]$item.SubItems.Add($entry.path)
                $item.Tag = $entry
                [void]$list.Items.Add($item)
            }
        } finally { $list.EndUpdate() }
    }
    $scan = {
        $rows = foreach ($group in @(Get-ProcessSnapshot -AllPaths | Group-Object -Property name,path | Sort-Object Name)) {
            $p = $group.Group[0]
            [pscustomobject]@{ name = $p.name; count = $group.Count; path = $p.path }
        }
        $state.rows = @($rows)
        & $populate
    }
    $accept = {
        if ($list.SelectedItems.Count -ne 1) { return }
        $state.selected = $list.SelectedItems[0].Tag
        $dialog.DialogResult = 'OK'
        $dialog.Close()
    }
    $filter.Add_TextChanged({ & $populate })
    $list.Add_DoubleClick({ & $accept })
    $bottom = New-Object Windows.Forms.FlowLayoutPanel
    $bottom.AutoSize = $true; $bottom.Dock = 'Fill'
    $bottom.Controls.Add((New-Button 'Rescan' { & $scan }))
    $ok = New-Button 'Use selected process' { & $accept }
    $bottom.Controls.Add($ok)
    $cancel = New-Button 'Cancel' { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel)
    $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    $layout.Controls.Add($bottom,0,3)
    try {
        & $scan
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.selected }
    } finally { $dialog.Dispose() }
}
function Show-ProgramEditor($existing, $discovered) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = if ($existing) { 'Edit program' } else { 'Add program' }
    $dialog.Size = New-Object Drawing.Size(850,445)
    $dialog.MinimumSize = New-Object Drawing.Size(650,415)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount = 3; $layout.RowCount = 9
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    foreach ($i in 0..6) { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    $dialog.Controls.Add($layout)
    $fields = @{}
    $labels = @('Display name','Process filename','Starter file','Arguments (optional)','Start in folder (optional)','Monitored EXE path (optional)')
    $keys = @('name','process','starter','arguments','workingDirectory','processPath')
    for ($i=0; $i -lt $keys.Count; $i++) {
        $box = New-Object Windows.Forms.TextBox
        $box.Dock = 'Fill'
        $layout.Controls.Add((New-Label $labels[$i]),0,$i)
        $layout.Controls.Add($box,1,$i)
        $fields[$keys[$i]] = $box
        if ($i -ne 2 -and $i -ne 4 -and $i -ne 5) { $layout.SetColumnSpan($box,2) }
        if ($existing) { $box.Text = [string]$existing.($keys[$i]) }
    }
    if ($existing) { $fields.process.Text = $existing.process + '.exe' }
    if ($discovered) {
        $fields.name.Text = $discovered.name
        $fields.process.Text = $discovered.name + '.exe'
        $fields.starter.Text = $discovered.path
        $fields.processPath.Text = $discovered.path
    }
    $layout.Controls.Add((New-Button 'Browse...' {
        $picker = New-Object Windows.Forms.OpenFileDialog
        $picker.Filter = 'Launchable files (*.exe;*.cmd;*.bat;*.ps1;*.lnk;*.vbs;*.js)|*.exe;*.cmd;*.bat;*.ps1;*.lnk;*.vbs;*.js|All files (*.*)|*.*'
        try { if ($picker.ShowDialog($dialog) -eq 'OK') { $fields.starter.Text = $picker.FileName } } finally { $picker.Dispose() }
    }),2,2)
    $layout.Controls.Add((New-Button 'Browse...' {
        $picker = New-Object Windows.Forms.FolderBrowserDialog
        try { if ($picker.ShowDialog($dialog) -eq 'OK') { $fields.workingDirectory.Text = $picker.SelectedPath } } finally { $picker.Dispose() }
    }),2,4)
    $layout.Controls.Add((New-Button 'Browse...' {
        $picker = New-Object Windows.Forms.OpenFileDialog
        $picker.Filter = 'Executable files (*.exe)|*.exe|All files (*.*)|*.*'
        try {
            if ($picker.ShowDialog($dialog) -eq 'OK') {
                $fields.processPath.Text = $picker.FileName
                $fields.process.Text = [IO.Path]::GetFileName($picker.FileName)
            }
        } finally { $picker.Dispose() }
    }),2,5)
    $hint = New-Label "Process filename is what must remain running, not necessarily the starter file.`nLeave monitored EXE path blank to match by filename; otherwise match the exact executable path.`nUse full paths. Environment variables such as %LOCALAPPDATA% are supported."
    $layout.Controls.Add($hint,0,6); $layout.SetColumnSpan($hint,3)
    $bottom = New-Object Windows.Forms.FlowLayoutPanel
    $bottom.AutoSize = $true; $bottom.Dock = 'Fill'; $bottom.FlowDirection = 'RightToLeft'
    $layout.Controls.Add($bottom,0,8); $layout.SetColumnSpan($bottom,3)
    $state = @{ result = $null }
    $save = New-Button 'Save' {
        try {
            $name = $fields.name.Text.Trim()
            $process = Normalize-ProcessName $fields.process.Text
            $starter = $fields.starter.Text.Trim().Trim('"')
            $working = $fields.workingDirectory.Text.Trim().Trim('"')
            $processPath = $fields.processPath.Text.Trim().Trim('"')
            if (-not $name -or -not $process -or -not $starter) { throw 'Enter a display name, process filename and starter file.' }
            if ($process -match '[\\/:*?"<>|]') { throw 'Enter a process filename only, such as discord.exe.' }
            if (-not [IO.Path]::IsPathRooted((Expand-PathValue $starter))) { throw 'Use a full path for the starter file.' }
            if (-not (Test-Path -LiteralPath (Expand-PathValue $starter) -PathType Leaf)) { throw 'The starter file does not exist. Choose a valid file.' }
            if ($working -and -not [IO.Path]::IsPathRooted((Expand-PathValue $working))) { throw 'Use a full path for the starting folder.' }
            if ($working -and -not (Test-Path -LiteralPath (Expand-PathValue $working) -PathType Container)) { throw 'The starting folder does not exist.' }
            if ($processPath) {
                $expanded = ConvertTo-MatchPath $processPath
                if (-not $expanded -or (Normalize-ProcessName ([IO.Path]::GetFileName($expanded))) -ine $process) {
                    throw 'The monitored EXE must be a full path with the same filename as the process.'
                }
            }
            $id = if ($existing) { $existing.id } else { [guid]::NewGuid().ToString() }
            $state.result = [pscustomobject]@{
                id = $id; name = $name; process = $process; starter = $starter
                arguments = $fields.arguments.Text; workingDirectory = $working; processPath = $processPath
                launchPolicy = if ($existing) { $existing.launchPolicy } else { New-LaunchPolicy }
                lifecyclePolicy = if ($existing) { $existing.lifecyclePolicy } else { New-LifecyclePolicy }
            }
            $dialog.DialogResult = 'OK'; $dialog.Close()
        } catch { Show-Error $_.Exception.Message }
    }
    $cancel = New-Button 'Cancel' { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel); $bottom.Controls.Add($save)
    $dialog.AcceptButton = $save; $dialog.CancelButton = $cancel
    try {
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.result }
    } finally { $dialog.Dispose() }
}
function Write-LaunchLog([string]$eventName,$program,[string]$detail = '') {
    # Best-effort diagnostics: do not log arguments or paths (may contain secrets).
    try {
        [void][IO.Directory]::CreateDirectory($script:ConfigDir)
        $log = Join-Path $script:ConfigDir 'launch.log'
        if ([IO.File]::Exists($log) -and (Get-Item -LiteralPath $log).Length -gt 262144) {
            Move-Item -LiteralPath $log -Destination ($log + '.bak') -Force
        }
        $safeName = ([string]$program.name) -replace '[\r\n\t]', ' '
        $safeId = ([string]$program.id) -replace '[\r\n\t]', ' '
        $line = "{0:o}  {1}  {2}  [{3}]" -f [datetime]::Now,$eventName,$safeName,$safeId
        if ($detail) { $line += '  ' + ($detail -replace '[\r\n\t]', ' ') }
        Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    } catch {}
}
function Start-Program($program) {
    $starter = Expand-PathValue $program.starter
    if (-not (Test-Path -LiteralPath $starter -PathType Leaf)) { throw "Starter file not found: $starter" }
    $starter = (Resolve-Path -LiteralPath $starter).ProviderPath
    $directory = if ($program.workingDirectory) { Expand-PathValue $program.workingDirectory } else { [IO.Path]::GetDirectoryName($starter) }
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "Starting folder not found: $directory" }
    $directory = (Resolve-Path -LiteralPath $directory).ProviderPath
    $arguments = $program.arguments
    $options = @{ FilePath = $starter; WorkingDirectory = $directory; ErrorAction = 'Stop' }
    if ([IO.Path]::GetExtension($starter) -ieq '.ps1') {
        # Use the user's normal Windows PowerShell execution policy.
        $options.FilePath = Join-Path $PSHOME 'powershell.exe'
        if (-not (Test-Path -LiteralPath $options.FilePath)) { $options.FilePath = 'powershell.exe' }
        $options.ArgumentList = '-NoProfile -File "' + $starter + '" ' + $arguments
    } elseif ($arguments) {
        $options.ArgumentList = $arguments
    }
    # Mark the target as pending BEFORE entering ShellExecute/UAC, which may
    # pump a nested Windows message loop. Never retry this call automatically.
    $key = Get-DetectionKey $program
    $script:Pending[$key] = [datetime]::MaxValue
    Write-LaunchLog 'REQUEST' $program
    try {
        Start-Process @options
        $script:Pending[$key] = [datetime]::Now.AddSeconds($program.launchPolicy.startupGraceSeconds)
        Write-LaunchLog 'RETURNED' $program
    } catch {
        $script:Pending.Remove($key)
        Write-LaunchLog 'FAILED' $program
        throw
    }
}

function New-Flow {
    $p = New-Object Windows.Forms.FlowLayoutPanel
    $p.AutoSize = $true; $p.Dock = 'Fill'; $p.WrapContents = $true
    return $p
}
function New-Combo {
    $c = New-Object Windows.Forms.ComboBox
    $c.DropDownStyle = 'DropDownList'; $c.Width = 220
    return $c
}
function Get-ProgramById([string]$id) {
    return ($script:Programs | Where-Object { $_.id -eq $id } | Select-Object -First 1)
}
function Get-SelectedGroup {
    $index = $script:GroupCombo.SelectedIndex - 2
    if ($index -ge 0 -and $index -lt $script:Groups.Count) { return $script:Groups[$index] }
}
function Get-SelectedProfile {
    $index = $script:ProfileCombo.SelectedIndex - 1
    if ($index -ge 0 -and $index -lt $script:Profiles.Count) { return $script:Profiles[$index] }
}
function Get-GroupPrograms {
    $group = Get-SelectedGroup
    if ($group) { return @($script:Programs | Where-Object { $_.id -in $group.members }) }
    if ($script:GroupCombo.SelectedIndex -eq 1) {
        $assigned = @($script:Groups | ForEach-Object { $_.members })
        return @($script:Programs | Where-Object { $_.id -notin $assigned })
    }
    return $script:Programs
}
function Get-VisiblePrograms {
    # Return in configuration order, NOT screen sorting order. Profile order
    # is independent. The bulk launch actions cannot include filtered-out rows.
    foreach ($p in @(Get-GroupPrograms)) {
        $row = $script:RowsById[$p.id]
        if ($row -and (Test-ViewMatch $row $script:SearchBox.Text ([string]$script:StatusCombo.SelectedItem))) { $p }
    }
}
function Get-VisibleRows {
    $rows = @(Get-VisiblePrograms | ForEach-Object { $script:RowsById[$_.id] })
    return @(Get-OrderedRows $rows $script:Ui.sortKey $script:Ui.descending)
}
function Update-Status([switch]$ForceRebuild) {
    $snapshot = @()
    if ($script:Programs.Count) {
        $names = @($script:Programs | ForEach-Object { $_.process })
        $pathNames = @($script:Programs | Where-Object { $_.processPath } | ForEach-Object { $_.process })
        # Metrics are opt-in and never collected while the app is hidden.
        $uptime = $script:Form.Visible -and $script:Ui.columns['uptime'].visible
        $memory = $script:Form.Visible -and $script:Ui.columns['memory'].visible
        $snapshot = @(Get-ProcessSnapshot -Names $names -PathNames $pathNames -IncludeUptime:$uptime -IncludeMemory:$memory)
    }
    $newRows = @{}
    foreach ($p in $script:Programs) {
        $membership = Get-MembershipText $p
        $status = Get-ProgramStatus $p $snapshot
        $metrics = Get-ProgramMetrics $p $snapshot
        $newRows[$p.id] = [pscustomobject]@{
            id=$p.id; program=$p; name=$p.name; status=$status
            uptime=$metrics.uptime; memory=$metrics.memory
            process=$p.process+'.exe'
            path=$(if ($p.processPath) { $p.processPath } else { 'Filename only' })
            starter=$p.starter; groups=$membership.groups; profiles=$membership.profiles
        }
    }
    $script:RowsById = $newRows
    Sync-List -Force:$ForceRebuild
}
function Set-ItemValues($item,$row) {
    $item.Text = $row.name
    $item.SubItems[1].Text = $row.status
    $item.SubItems[2].Text = Format-Uptime $row.uptime
    $item.SubItems[3].Text = $row.process
    $item.SubItems[4].Text = $row.groups
    $item.SubItems[5].Text = $row.profiles
    $item.SubItems[6].Text = $row.path
    $item.SubItems[7].Text = $row.starter
    $item.SubItems[8].Text = Format-Memory $row.memory
    $item.Tag = $row.program
    $item.ForeColor = Get-StatusColor $row.status
    $item.ToolTipText = "$($row.name)`nStatus: $($row.status)`nMonitored path: $($row.path)`nStarter: $($row.starter)"
}
function Reset-StatusGroups {
    # Called only with an empty Items collection. Never reuse a group from
    # a previous native ListView handle or assign a group to a hosted row.
    $script:List.Groups.Clear()
    $script:StatusGroups = @{}
    $script:List.ShowGroups = $script:Ui.groupByStatus
    if ($script:Ui.groupByStatus) {
        foreach ($status in @('Running','Starting','Not running','Path unknown','Invalid path')) {
            $group = New-Object Windows.Forms.ListViewGroup($status)
            [void]$script:List.Groups.Add($group)
            $script:StatusGroups[$status] = $group
        }
    }
}
function Sync-List([switch]$Force,[switch]$ThemeChanged) {
    if ($script:RebuildingList -or -not $script:List) { return }
    $rows = @(Get-VisibleRows)
    $currentIds = @($script:List.Items | ForEach-Object { $_.Tag.id })
    $desiredIds = @($rows | ForEach-Object { $_.id })
    $recreate = $Force -or $ThemeChanged -or ($script:List.ShowGroups -ne $script:Ui.groupByStatus) -or (($currentIds -join '|') -cne ($desiredIds -join '|'))
    # A status transition requires a new detached item rather than reparenting
    # an item already hosted by WinForms. Ordinary refreshes only update text.
    if (-not $recreate -and $script:Ui.groupByStatus) {
        for ($i=0; $i -lt $rows.Count; $i++) {
            if (-not [object]::ReferenceEquals($script:List.Items[$i].Group,$script:StatusGroups[$rows[$i].status])) {
                $recreate = $true; break
            }
        }
    }
    $selectedId = if ($script:List.SelectedItems.Count) { $script:List.SelectedItems[0].Tag.id } else { '' }
    $topId = ''
    try { if ($script:List.TopItem) { $topId = $script:List.TopItem.Tag.id } } catch {}
    $script:RebuildingList = $true
    $script:List.BeginUpdate()
    try {
        if ($recreate) {
            # Remove all hosted rows and their group ownership before changing
            # GridLines/theme (which can recreate the native control handle).
            $script:List.Items.Clear()
            $script:List.Groups.Clear()
            if ($ThemeChanged) { Apply-Theme }
            Reset-StatusGroups
            foreach ($row in $rows) {
                $item = New-Object Windows.Forms.ListViewItem($row.name)
                for ($i=1; $i -lt $script:List.Columns.Count; $i++) { [void]$item.SubItems.Add('') }
                $item.ImageKey = Get-AppIconKey $row.program
                Set-ItemValues $item $row
                if ($script:Ui.groupByStatus) {
                    $item.Group = $script:StatusGroups[$row.status]
                }
                # Assign the group while detached, then host the item once.
                if ($null -eq $item.ListView) { [void]$script:List.Items.Add($item) }
                elseif (-not [object]::ReferenceEquals($item.ListView,$script:List)) { throw 'List item belongs to another control.' }
                $item.Checked = $script:CheckedIds.ContainsKey($row.id)
                if ($row.id -eq $selectedId) { $item.Selected = $true; $item.Focused = $true }
            }
            if ($topId) {
                try {
                    $top = $script:List.Items | Where-Object { $_.Tag.id -eq $topId } | Select-Object -First 1
                    if ($top) { $script:List.TopItem = $top }
                } catch {}
            }
        } else {
            for ($i=0; $i -lt $rows.Count; $i++) { Set-ItemValues $script:List.Items[$i] $rows[$i] }
        }
    } finally { $script:List.EndUpdate(); $script:RebuildingList = $false }
    Update-ViewSummary
}
function Update-ViewSummary {
    if (-not $script:Summary -or -not $script:Tray -or -not $script:List) { return }
    $counts = @{ 'Running'=0; 'Starting'=0; 'Not running'=0; 'Path unknown'=0; 'Invalid path'=0 }
    foreach ($row in $script:RowsById.Values) { $counts[$row.status]++ }
    $checkedShown = @($script:List.Items | Where-Object { $script:CheckedIds.ContainsKey($_.Tag.id) }).Count
    $script:Summary.Text = "$($script:List.Items.Count) shown / $($script:Programs.Count) configured | $checkedShown checked (shown) | $($counts['Running']) running | $($counts['Not running']) missing | $($counts['Starting']) starting | $($counts['Path unknown'] + $counts['Invalid path']) uncertain"
    $script:Tray.Text = "Program Starter: $($counts['Not running']) missing, $($counts['Running']) running"
}
function Rebuild-List { Update-Status -ForceRebuild }
function Apply-Columns {
    $script:ApplyingColumns = $true
    try {
        for ($i=0; $i -lt $script:ColumnDefinitions.Count; $i++) {
            $d = $script:ColumnDefinitions[$i]
            $pref = $script:Ui.columns[$d.key]
            $script:List.Columns[$i].Width = if ($pref.visible) { $pref.width } else { 0 }
            $arrow = if ($script:Ui.sortKey -eq $d.key) { if ($script:Ui.descending) { ' ▼' } else { ' ▲' } } else { '' }
            $script:List.Columns[$i].Text = $d.title + $arrow
        }
    } finally { $script:ApplyingColumns = $false }
}
function Show-ColumnEditor {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'Visible columns'
    $dialog.Size = New-Object Drawing.Size(450,450)
    $dialog.MinimumSize = New-Object Drawing.Size(400,400)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount=1; $layout.RowCount=3
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    $dialog.Controls.Add($layout)
    $layout.Controls.Add((New-Label "Choose which columns to show.`nProgram and Status are always visible."),0,0)
    $list = New-Object Windows.Forms.CheckedListBox
    $list.Dock='Fill'; $list.CheckOnClick=$true
    foreach ($d in $script:ColumnDefinitions) { [void]$list.Items.Add($d.title,[bool]$script:Ui.columns[$d.key].visible) }
    $list.Add_ItemCheck({
        param($sender,$e)
        if ($e.Index -in @(0,1)) { $e.NewValue = 'Checked' }
    })
    $layout.Controls.Add($list,0,1)
    $bottom = New-Flow
    $save = New-Button 'Apply' { $dialog.DialogResult='OK'; $dialog.Close() }
    $cancel = New-Button 'Cancel' { $dialog.DialogResult='Cancel'; $dialog.Close() }
    $bottom.Controls.Add($save); $bottom.Controls.Add($cancel)
    $dialog.AcceptButton=$save; $dialog.CancelButton=$cancel
    $layout.Controls.Add($bottom,0,2)
    $script:DialogOpen = $true
    try {
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') {
            for ($i=0; $i -lt $script:ColumnDefinitions.Count; $i++) {
                $script:Ui.columns[$script:ColumnDefinitions[$i].key].visible = $list.GetItemChecked($i)
            }
            if (-not $script:Ui.columns[$script:Ui.sortKey].visible) { $script:Ui.sortKey='name'; $script:Ui.descending=$false }
            Apply-Columns
            Update-Status
            Save-UiPreferences
        }
    } finally { $script:DialogOpen=$false; $dialog.Dispose() }
}
function Reset-ViewPreferences {
    $script:Ui = New-UiPreferences
    $script:ThemeCombo.SelectedItem = $script:Ui.theme
    $script:GroupStatusCheck.Checked = $false
    Sync-List -Force -ThemeChanged
    Apply-Columns
    Update-Status -ForceRebuild
    Save-UiPreferences
}
function Refresh-Filters([string]$groupId,[string]$profileId,[bool]$ungrouped) {
    $script:RefreshingFilters = $true
    try {
        $script:GroupCombo.Items.Clear()
        [void]$script:GroupCombo.Items.Add('All programs')
        [void]$script:GroupCombo.Items.Add('Ungrouped')
        $gi = if ($ungrouped) { 1 } else { 0 }
        for ($i=0; $i -lt $script:Groups.Count; $i++) {
            [void]$script:GroupCombo.Items.Add('Group: ' + $script:Groups[$i].name)
            if ($script:Groups[$i].id -eq $groupId) { $gi = $i + 2 }
        }
        $script:GroupCombo.SelectedIndex = $gi
        $script:ProfileCombo.Items.Clear()
        [void]$script:ProfileCombo.Items.Add('Select a profile...')
        $pi = 0
        for ($i=0; $i -lt $script:Profiles.Count; $i++) {
            [void]$script:ProfileCombo.Items.Add($script:Profiles[$i].name)
            if ($script:Profiles[$i].id -eq $profileId) { $pi = $i + 1 }
        }
        $script:ProfileCombo.SelectedIndex = $pi
        $script:TrayCheck.Checked = $script:TrayMode
    } finally { $script:RefreshingFilters = $false }
    Rebuild-List
    Update-TrayProfiles
}
function Commit-Config($programs,$groups,$profiles,[bool]$tray,[string]$groupId = '',[string]$profileId = '') {
    if ($script:Busy) { Show-Error 'Finish or cancel the launch queue before editing configuration.'; return $false }
    $ungrouped = $script:GroupCombo.SelectedIndex -eq 1
    if (-not $groupId) { $groupId = (Get-SelectedGroup).id }
    if (-not $profileId) { $profileId = (Get-SelectedProfile).id }
    try {
        $config = Convert-Config (New-Config $programs $groups $profiles $tray)
        Save-Config $config
    } catch { Show-Error ("Could not save configuration: " + $_.Exception.Message); return $false }
    Disable-Watchdog
    $script:Programs = @($config.programs)
    $script:Groups = @($config.groups)
    $script:Profiles = @($config.profiles)
    $script:TrayMode = $tray
    foreach ($id in @($script:CheckedIds.Keys)) {
        if ($id -notin @($script:Programs | ForEach-Object { $_.id })) { $script:CheckedIds.Remove($id) }
    }
    Refresh-Filters $groupId $profileId $ungrouped
    $script:Message.Text = 'Configuration saved.'
    return $true
}
function Commit-Programs($newPrograms) {
    $newPrograms = @(Remove-DanglingDependencies $newPrograms)
    $memberships = Remove-DanglingMemberships $newPrograms $script:Groups $script:Profiles
    [void](Commit-Config $newPrograms $memberships.groups $memberships.profiles $script:TrayMode)
}
function Get-SelectedProgram {
    if ($script:List.SelectedItems.Count -eq 1) { return $script:List.SelectedItems[0].Tag }
    Show-Error 'Highlight a program row first.'
}
function Show-LaunchPolicyEditor($program) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = "Launch policy - $($program.name)"
    $dialog.Size = New-Object Drawing.Size(760,650)
    $dialog.MinimumSize = New-Object Drawing.Size(620,580)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount = 2; $layout.RowCount = 10
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
    foreach ($i in 0..9) {
        $style = if ($i -eq 7) { New-Object Windows.Forms.RowStyle('Percent',100) } else { New-Object Windows.Forms.RowStyle('AutoSize') }
        [void]$layout.RowStyles.Add($style)
    }
    $dialog.Controls.Add($layout)
    $policy = $program.launchPolicy
    $numbers = @{}
    $keys = @('startupGraceSeconds','dependencyTimeoutSeconds','readinessTimeoutSeconds')
    $labels = @('Startup grace (seconds)','Dependency timeout (seconds)','Readiness timeout (seconds)')
    for ($i=0; $i -lt 3; $i++) {
        $number = New-Object Windows.Forms.NumericUpDown
        $number.Minimum=1; $number.Maximum=3600; $number.Value=$policy.($keys[$i]); $number.Width=100
        $numbers[$keys[$i]] = $number
        $layout.Controls.Add((New-Label $labels[$i]),0,$i); $layout.Controls.Add($number,1,$i)
    }
    $mode = New-Combo
    $modes = @('Process','Window','Service','Tcp','File')
    foreach ($item in @('Process running','Main window available','Windows service running','Local TCP port accepting connections','Local file/folder exists')) { [void]$mode.Items.Add($item) }
    $mode.Width=340; $mode.SelectedIndex=[array]::IndexOf($modes,[string]$policy.readinessMode)
    $layout.Controls.Add((New-Label 'Readiness condition'),0,3); $layout.Controls.Add($mode,1,3)
    $target = New-Object Windows.Forms.TextBox
    $target.Dock='Fill'; $target.Text=$policy.readinessTarget
    $targetLabel = New-Label 'Condition target'
    $layout.Controls.Add($targetLabel,0,4); $layout.Controls.Add($target,1,4)
    $updateTarget = {
        $target.Enabled = $mode.SelectedIndex -ge 2
        $targetLabel.Text = @('Not required','Not required','Exact service name','IPv4 loopback port','Full local file/folder path')[$mode.SelectedIndex]
    }
    $mode.Add_SelectedIndexChanged($updateTarget)
    & $updateTarget
    $wait = New-Object Windows.Forms.CheckBox
    $wait.AutoSize=$true; $wait.Text='Wait for readiness before continuing the queue'
    $wait.Checked=$policy.waitForReadiness
    $layout.Controls.Add($wait,0,5); $layout.SetColumnSpan($wait,2)
    $caption = New-Label 'Prerequisites (must already be ready before this application is launched):'
    $layout.Controls.Add($caption,0,6); $layout.SetColumnSpan($caption,2)
    $list = New-Object Windows.Forms.CheckedListBox
    $list.Dock='Fill'; $list.CheckOnClick=$true; $list.HorizontalScrollbar=$true
    $choices = @($script:Programs | Where-Object { $_.id -ne $program.id } | Sort-Object name,id)
    foreach ($choice in $choices) {
        [void]$list.Items.Add("$($choice.name) [$($choice.process).exe]",($choice.id -in $policy.dependencies))
    }
    $layout.Controls.Add($list,0,7); $layout.SetColumnSpan($list,2)
    $hint = New-Label "Readiness always requires the monitored process to be running. Dependencies use their own readiness conditions.`nPut prerequisites before this app in each profile, or run them separately. No automatic retries or launches.`nThe grace period prevents repeated launch requests; keep it generous for UAC or slow applications."
    $hint.MaximumSize=New-Object Drawing.Size(590,0)
    $layout.Controls.Add($hint,0,8); $layout.SetColumnSpan($hint,2)
    $bottom=New-Flow; $bottom.FlowDirection='RightToLeft'
    $layout.Controls.Add($bottom,0,9); $layout.SetColumnSpan($bottom,2)
    $result=@{ program=$null }
    $save=New-Button 'Save' {
        try {
            $newPolicy = New-LaunchPolicy
            foreach ($key in $keys) { $newPolicy.$key=[int]$numbers[$key].Value }
            $newPolicy.readinessMode=$modes[$mode.SelectedIndex]
            $newPolicy.readinessTarget=$target.Text
            $newPolicy.waitForReadiness=$wait.Checked
            $newPolicy.dependencies=@(foreach ($index in $list.CheckedIndices) { $choices[$index].id })
            $copy=$program | Select-Object *
            $copy.launchPolicy=Convert-LaunchPolicy $newPolicy
            $candidate=@($script:Programs | ForEach-Object { if ($_.id -eq $copy.id) { $copy } else { $_ } })
            Assert-LaunchDependencies $candidate
            $result.program=$copy
            $dialog.DialogResult='OK'; $dialog.Close()
        } catch { Show-Error $_.Exception.Message }
    }
    $cancel=New-Button 'Cancel' { $dialog.DialogResult='Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel); $bottom.Controls.Add($save)
    $dialog.AcceptButton=$save; $dialog.CancelButton=$cancel
    try {
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $result.program }
    } finally { $dialog.Dispose() }
}
function Edit-LaunchPolicy {
    if ($script:Busy -or $script:DialogOpen) { return }
    $old=Get-SelectedProgram
    if (-not $old) { return }
    $script:DialogOpen=$true
    try {
        $new=Show-LaunchPolicyEditor $old
        if ($new) { Commit-Programs @($script:Programs | ForEach-Object { if ($_.id -eq $new.id) { $new } else { $_ } }) }
    } finally { $script:DialogOpen=$false }
}
function Show-LaunchHistory {
    if ($script:DialogOpen) { return }
    $script:DialogOpen=$true
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Launch history (last 250 events)'
    $dialog.Size=New-Object Drawing.Size(900,550)
    $dialog.StartPosition='CenterParent'; $dialog.Font=$script:Form.Font
    $layout=New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock='Fill'; $layout.RowCount=2; $layout.ColumnCount=1
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    $dialog.Controls.Add($layout)
    $box=New-Object Windows.Forms.TextBox
    $box.Multiline=$true; $box.ReadOnly=$true; $box.WordWrap=$false; $box.ScrollBars='Both'; $box.Dock='Fill'
    $box.Font=New-Object Drawing.Font('Consolas',10)
    $layout.Controls.Add($box,0,0)
    $refresh={
        try {
            $file=Join-Path $script:ConfigDir 'launch.log'
            $lines=@(foreach ($path in @(($file+'.bak'),$file)) {
                if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path -Tail 250 -Encoding UTF8 }
            })
            $box.Lines=[string[]]@($lines | Select-Object -Last 250)
            if (-not $box.Text) { $box.Text='No launch events recorded yet.' }
            $box.SelectionStart=$box.Text.Length; $box.ScrollToCaret()
        } catch { $box.Text='Could not read launch history.' }
    }
    $buttons=New-Flow
    $buttons.Controls.Add((New-Button 'Refresh' $refresh))
    $buttons.Controls.Add((New-Button 'Close' { $dialog.Close() }))
    $layout.Controls.Add($buttons,0,1)
    try {
        & $refresh
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        [void]$dialog.ShowDialog($script:Form)
    } finally { $dialog.Dispose(); $script:DialogOpen=$false }
}

function Disable-Watchdog {
    $script:WatchdogEnabled=$false
    $script:WatchdogStates=@{}
    if ($script:WatchdogCheck -and $script:WatchdogCheck.Checked) { $script:WatchdogCheck.Checked=$false }
    if ($script:TrayWatchdog) { $script:TrayWatchdog.Checked=$false }
}
function Update-Watchdog {
    if (-not $script:WatchdogEnabled -or $script:Busy -or $script:DialogOpen -or $script:QueueTickActive -or $script:ExitRequested) { return }
    foreach ($p in $script:Programs) {
        if (-not $p.lifecyclePolicy.watchdog -or -not $p.processPath -or -not (ConvertTo-MatchPath $p.processPath)) { continue }
        if (@($script:Programs | Where-Object { Test-OverlappingTarget $p $_ }).Count) { continue }
        if (-not $script:RowsById.ContainsKey($p.id)) { continue }
        if (-not $script:WatchdogStates.ContainsKey($p.id)) { $script:WatchdogStates[$p.id]=New-WatchdogState }
        if (Test-WatchdogTrigger $script:WatchdogStates[$p.id] $script:RowsById[$p.id].status ([datetime]::UtcNow)) {
            Write-LaunchLog 'WATCHDOG_REQUEST' $p
            Begin-Queue @([pscustomobject]@{program=$p;delaySeconds=0}) ('Watchdog: '+$p.name)
            return
        }
    }
}
function Show-LifecycleEditor {
    if ($script:Busy -or $script:DialogOpen) { return }
    $program=Get-SelectedProgram
    if (-not $program) { return }
    $script:DialogOpen=$true
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text="Lifecycle policy - $($program.name)"
    $dialog.Size=New-Object Drawing.Size(650,350)
    $dialog.MinimumSize=New-Object Drawing.Size(550,340)
    $dialog.StartPosition='CenterParent'; $dialog.Font=$script:Form.Font
    $layout=New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock='Fill'; $layout.Padding=New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount=1; $layout.RowCount=5
    foreach ($i in 0..4) {
        $style=if ($i -eq 3) { New-Object Windows.Forms.RowStyle('Percent',100) } else { New-Object Windows.Forms.RowStyle('AutoSize') }
        [void]$layout.RowStyles.Add($style)
    }
    $dialog.Controls.Add($layout)
    $watch=New-Object Windows.Forms.CheckBox
    $watch.Text='Eligible for optional watchdog restart'; $watch.AutoSize=$true
    $watch.Checked=$program.lifecyclePolicy.watchdog
    $layout.Controls.Add($watch,0,0)
    $protect=New-Object Windows.Forms.CheckBox
    $protect.Text='Protect from Stop / Restart commands'; $protect.AutoSize=$true
    $protect.Checked=$program.lifecyclePolicy.protectFromStop
    $layout.Controls.Add($protect,0,1)
    $numbers=New-Flow
    $numbers.Controls.Add((New-Label 'Graceful stop timeout (seconds):'))
    $seconds=New-Object Windows.Forms.NumericUpDown
    $seconds.Minimum=5; $seconds.Maximum=120; $seconds.Value=$program.lifecyclePolicy.stopTimeoutSeconds
    $numbers.Controls.Add($seconds); $layout.Controls.Add($numbers,0,2)
    $hint=New-Label "A verified executable path is required for stop/restart and watchdog use.`nWatchdog is OFF at every new session. Enable it explicitly on the main window.`nIt only restarts apps observed running, after 10 seconds missing; max 3/hour.`nStop asks the app to close its main window. It never force-kills."
    $hint.MaximumSize=New-Object Drawing.Size(550,0)
    $layout.Controls.Add($hint,0,3)
    $buttons=New-Flow; $buttons.FlowDirection='RightToLeft'
    $save=New-Button 'Save' {
        try {
            if ($watch.Checked -and (-not $program.processPath -or -not (ConvertTo-MatchPath $program.processPath))) { throw 'Set a full monitored executable path before enabling watchdog.' }
            if ($watch.Checked -and @($script:Programs | Where-Object { Test-OverlappingTarget $program $_ }).Count) { throw 'Resolve overlapping process detection targets before enabling watchdog.' }
            $copy=$program | Select-Object *
            $copy.lifecyclePolicy=Convert-LifecyclePolicy ([pscustomobject]@{watchdog=$watch.Checked;protectFromStop=$protect.Checked;stopTimeoutSeconds=[int]$seconds.Value})
            $ok=Commit-Config @($script:Programs | ForEach-Object { if ($_.id -eq $program.id) { $copy } else { $_ } }) $script:Groups $script:Profiles $script:TrayMode
            if ($ok) { $dialog.DialogResult='OK'; $dialog.Close() }
        } catch { Show-Error $_.Exception.Message }
    }
    $cancel=New-Button 'Cancel' { $dialog.DialogResult='Cancel'; $dialog.Close() }
    $buttons.Controls.Add($cancel); $buttons.Controls.Add($save); $layout.Controls.Add($buttons,0,4)
    $dialog.AcceptButton=$save; $dialog.CancelButton=$cancel
    try {
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        [void]$dialog.ShowDialog($script:Form)
    } finally { $dialog.Dispose(); $script:DialogOpen=$false }
}
function Finish-StopQueue([bool]$cancelled) {
    $q=$script:StopQueue
    if (-not $q) { return }
    $script:StopQueue=$null
    $script:QueueTimer.Stop()
    Set-QueueBusy $false
    $prefix=if ($cancelled) { 'Cancelled' } else { 'Finished' }
    $script:Message.Text="$prefix $($q.label): $($q.stopped) closed, $($q.skipped) skipped, $($q.errors.Count) errors."
    Write-LaunchLog $(if ($cancelled) {'STOP_QUEUE_CANCEL'} else {'STOP_QUEUE_COMPLETE'}) $null
    Update-Status
    if ($q.errors.Count) {
        if ($script:Form.Visible) { Show-Error ($q.errors -join "`n`n") }
        else { $script:LastQueueErrors=$q.errors -join "`n`n"; $script:Tray.ShowBalloonTip(4000,'Program Starter',$script:Message.Text,'Warning') }
    }
}
function Update-StopQueue {
    if ($script:QueueTickActive -or -not $script:StopQueue) { return }
    $script:QueueTickActive=$true
    $script:QueueTimer.Stop()
    $restart=$null
    try {
        $q=$script:StopQueue
        if ($q.cancelRequested) { Finish-StopQueue $true; return }
        if ($q.index -ge $q.programs.Count) { Finish-StopQueue $false; return }
        $p=$q.programs[$q.index]
        try {
            $status=Get-LaunchProcessStatus $p
            if ($q.phase -eq 'Waiting') {
                if ($status -eq 'Not running') {
                    $q.stopped++
                    Write-LaunchLog 'STOPPED' $p
                    if ($q.restart) { $restart=$p }
                } elseif ([datetime]::UtcNow -ge $q.deadline) { throw 'Graceful close timed out. No force-kill or restart was attempted.' }
                else { $script:Message.Text="Waiting for $($p.name) to close..."; return }
            } elseif ($status -eq 'Not running') {
                $q.skipped++
                Write-LaunchLog 'STOP_SKIP_NOT_RUNNING' $p
            } elseif ($status -ne 'Running') { throw "Cannot safely stop: $status." }
            else {
                $reason=Get-StopProtection $p $script:Programs $script:Groups $script:Profiles $q.bulk
                if ($reason) {
                    $q.skipped++
                    $q.errors+=@("$($p.name): $reason")
                    Write-LaunchLog 'STOP_PROTECTED' $p
                } else {
                    Write-LaunchLog 'STOP_REQUEST' $p
                    Request-GracefulProgramClose $p
                    $q.phase='Waiting'
                    $q.deadline=[datetime]::UtcNow.AddSeconds($p.lifecyclePolicy.stopTimeoutSeconds)
                    return
                }
            }
        } catch {
            $q.errors+=@("$($p.name): $($_.Exception.Message)")
            Write-LaunchLog 'STOP_FAILED' $p
        }
        $q.index++; $q.phase='Gate'
        if ($q.cancelRequested) { $restart=$null; Finish-StopQueue $true }
        elseif ($q.index -ge $q.programs.Count) { Finish-StopQueue $false }
    } finally {
        $script:QueueTickActive=$false
        if ($script:StopQueue -and -not $script:Form.IsDisposed) { $script:QueueTimer.Start() }
    }
    if ($restart -and -not $script:ExitRequested) {
        Write-LaunchLog 'RESTART_REQUEST' $restart
        Begin-Queue @([pscustomobject]@{program=$restart;delaySeconds=0}) ('Restart: '+$restart.name)
    }
}
function Begin-StopQueue($programs,[string]$label,[bool]$restart,[bool]$bulk) {
    if ($script:Busy -or $script:DialogOpen -or $script:QueueTickActive) { return }
    $programs=@($programs | Where-Object { $_ })
    if (-not $programs.Count) { return }
    $script:DialogOpen=$true
    try {
        $message="Gracefully close $label? Applications may prompt you to save your work. Nothing will be force-killed. Watchdog will be paused."
        if ($bulk) { $message+="`nShared applications, protected apps and running prerequisites will be skipped." }
        elseif (Test-SharedMembership $programs[0] $script:Groups $script:Profiles) { $message+="`nThis application belongs to multiple groups or profiles; other uses may be affected." }
        if ($restart) { $message+="`nAfter the process exits, request a normal dependency-aware launch." }
        $answer=[Windows.Forms.MessageBox]::Show($message,'Confirm graceful close','YesNo','Question')
    } finally { $script:DialogOpen=$false }
    if ($answer -ne 'Yes') { return }
    Disable-Watchdog
    $script:StopQueue=@{programs=$programs;label=$label;index=0;phase='Gate';deadline=$null;restart=$restart;bulk=$bulk;cancelRequested=$false;stopped=0;skipped=0;errors=@()}
    Set-QueueBusy $true
    $script:QueueTimer.Start()
}
function Stop-SelectedApplication([bool]$restart) {
    if ($script:Busy -or $script:DialogOpen) { return }
    $program=Get-SelectedProgram
    if ($program) { Begin-StopQueue @($program) $program.name $restart $false }
}
function Stop-SelectedProfile {
    if ($script:Busy -or $script:DialogOpen) { return }
    $launchProfile=Get-SelectedProfile
    if (-not $launchProfile) { Show-Error 'Select a launch profile first.'; return }
    $programs=@($launchProfile.steps | ForEach-Object { Get-ProgramById $_.programId })
    [array]::Reverse($programs)
    Begin-StopQueue $programs ('profile '+$launchProfile.name) $false $true
}

function Show-CollectionEditor($existing,[bool]$isProfile) {
    $dialog = New-Object Windows.Forms.Form
    $kind = if ($isProfile) { 'launch profile' } else { 'program group' }
    $dialog.Text = if ($existing) { "Edit $kind" } else { "New $kind" }
    $dialog.Size = New-Object Drawing.Size(815,600)
    $dialog.MinimumSize = New-Object Drawing.Size(640,470)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount = 1; $layout.RowCount = 5
    foreach ($style in @('AutoSize','AutoSize','Percent','AutoSize','AutoSize')) {
        if ($style -eq 'Percent') { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
        else { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
    }
    $dialog.Controls.Add($layout)
    $nameRow = New-Flow
    $nameRow.Controls.Add((New-Label 'Name:'))
    $nameBox = New-Object Windows.Forms.TextBox; $nameBox.Width = 420
    if ($existing) { $nameBox.Text = $existing.name }
    $nameRow.Controls.Add($nameBox)
    $layout.Controls.Add($nameRow,0,0)
    $hint = if ($isProfile) {
        "Tick apps to include. Checked rows launch top-to-bottom, ignoring unchecked rows.`nSelect a row to move it or set its delay (seconds before that missing app starts)."
    } else {
        "Tick every application that belongs to this group.`nApplications may belong to multiple groups and profiles independently."
    }
    $layout.Controls.Add((New-Label $hint),0,1)
    $list = New-ListView; $list.CheckBoxes = $true
    [void]$list.Columns.Add('Application',270)
    [void]$list.Columns.Add('Process / monitored path',300)
    if ($isProfile) { [void]$list.Columns.Add('Delay before launch (sec)',175) }
    $layout.Controls.Add($list,0,2)
    $orderedIds = @()
    $delays = @{}
    if ($existing -and $isProfile) {
        foreach ($step in $existing.steps) { $orderedIds += $step.programId; $delays[$step.programId] = $step.delaySeconds }
    } elseif ($existing) { $orderedIds = @($existing.members) }
    $allIds = @($orderedIds) + @($script:Programs | Where-Object { $_.id -notin $orderedIds } | ForEach-Object { $_.id })
    foreach ($id in $allIds) {
        $program = Get-ProgramById $id
        if (-not $program) { continue }
        $row = New-Object Windows.Forms.ListViewItem($program.name)
        [void]$row.SubItems.Add($(if ($program.processPath) { $program.processPath } else { $program.process + '.exe' }))
        $row.Tag = $program.id
        if ($isProfile) {
            $delay = if ($delays.ContainsKey($id)) { $delays[$id] } else { 0 }
            [void]$row.SubItems.Add([string]$delay)
        }
        [void]$list.Items.Add($row)
        $row.Checked = $id -in $orderedIds
    }
    $tools = New-Flow
    $state = @{ result = $null; settingDelay = $false }
    $tools.Controls.Add((New-Button 'Tick all' { foreach ($row in $list.Items) { $row.Checked = $true } }))
    $tools.Controls.Add((New-Button 'Untick all' { foreach ($row in $list.Items) { $row.Checked = $false } }))
    if ($isProfile) {
        $moveRow = {
            param([int]$direction)
            if ($list.SelectedItems.Count -ne 1) { return }
            $row = $list.SelectedItems[0]; $index = $row.Index; $target = $index + $direction
            if ($target -lt 0 -or $target -ge $list.Items.Count) { return }
            $wasChecked = $row.Checked
            $list.Items.RemoveAt($index)
            [void]$list.Items.Insert($target,$row)
            $row.Checked = $wasChecked
            $row.Selected = $true; $row.Focused = $true; $row.EnsureVisible()
        }
        $tools.Controls.Add((New-Button 'Move up' { & $moveRow -1 }))
        $tools.Controls.Add((New-Button 'Move down' { & $moveRow 1 }))
        $tools.Controls.Add((New-Label 'Delay (sec):'))
        $delayBox = New-Object Windows.Forms.NumericUpDown
        $delayBox.Minimum = 0; $delayBox.Maximum = 3600; $delayBox.Width = 85; $delayBox.Enabled = $false
        $tools.Controls.Add($delayBox)
        $list.Add_SelectedIndexChanged({
            $state.settingDelay = $true
            try {
                $delayBox.Enabled = ($list.SelectedItems.Count -eq 1)
                if ($delayBox.Enabled) { $delayBox.Value = [decimal]$list.SelectedItems[0].SubItems[2].Text }
            } finally { $state.settingDelay = $false }
        })
        $delayBox.Add_ValueChanged({
            if (-not $state.settingDelay -and $list.SelectedItems.Count -eq 1) {
                $list.SelectedItems[0].SubItems[2].Text = [string][int]$delayBox.Value
            }
        })
    }
    $layout.Controls.Add($tools,0,3)
    $bottom = New-Flow; $bottom.FlowDirection = 'RightToLeft'
    $save = New-Button 'Save' {
        try {
            $name = $nameBox.Text.Trim()
            if (-not $name) { throw 'Enter a name.' }
            $id = if ($existing) { $existing.id } else { [guid]::NewGuid().ToString() }
            $collection = if ($isProfile) { $script:Profiles } else { $script:Groups }
            if (@($collection | Where-Object { $_.name -ieq $name -and $_.id -ne $id }).Count -gt 0) { throw 'That name is already in use.' }
            if ($isProfile) {
                $steps = foreach ($row in $list.Items) {
                    if ($row.Checked) {
                        [pscustomobject]@{ programId = [string]$row.Tag; delaySeconds = [int]$row.SubItems[2].Text }
                    }
                }
                $state.result = [pscustomobject]@{ id = $id; name = $name; steps = @($steps | Where-Object { $null -ne $_ }) }
            } else {
                $members = foreach ($row in $list.Items) { if ($row.Checked) { [string]$row.Tag } }
                $state.result = [pscustomobject]@{ id = $id; name = $name; members = @($members | Where-Object { $null -ne $_ }) }
            }
            $dialog.DialogResult = 'OK'; $dialog.Close()
        } catch { Show-Error $_.Exception.Message }
    }
    $cancel = New-Button 'Cancel' { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel); $bottom.Controls.Add($save)
    $dialog.AcceptButton = $save; $dialog.CancelButton = $cancel
    $layout.Controls.Add($bottom,0,4)
    try { try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.result } }
    finally { $dialog.Dispose() }
}
function Show-MembershipEditor($program) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = 'Memberships - ' + $program.name
    $dialog.Size = New-Object Drawing.Size(720,490); $dialog.MinimumSize = New-Object Drawing.Size(550,350)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount = 2; $layout.RowCount = 4
    foreach ($i in 1..2) { [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',50))) }
    foreach ($style in @('AutoSize','AutoSize','Percent','AutoSize')) {
        if ($style -eq 'Percent') { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
        else { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
    }
    $dialog.Controls.Add($layout)
    $hint = New-Label "Tick or untick memberships independently.`nNewly joined profiles append this app at the end with zero delay."
    $layout.Controls.Add($hint,0,0); $layout.SetColumnSpan($hint,2)
    $layout.Controls.Add((New-Label 'Program groups'),0,1)
    $layout.Controls.Add((New-Label 'Launch profiles'),1,1)
    $groupList = New-ListView; $groupList.CheckBoxes = $true
    [void]$groupList.Columns.Add('Group',265)
    $profileList = New-ListView; $profileList.CheckBoxes = $true
    [void]$profileList.Columns.Add('Profile',265)
    foreach ($g in $script:Groups) {
        $row = New-Object Windows.Forms.ListViewItem($g.name); $row.Tag = $g.id
        [void]$groupList.Items.Add($row); $row.Checked = $program.id -in $g.members
    }
    foreach ($p in $script:Profiles) {
        $row = New-Object Windows.Forms.ListViewItem($p.name); $row.Tag = $p.id
        [void]$profileList.Items.Add($row); $row.Checked = $program.id -in @($p.steps | ForEach-Object { $_.programId })
    }
    $layout.Controls.Add($groupList,0,2); $layout.Controls.Add($profileList,1,2)
    $bottom = New-Flow; $bottom.FlowDirection = 'RightToLeft'
    $state = @{ result = $null }
    $save = New-Button 'Save' {
        $newGroups = foreach ($g in $script:Groups) {
            $row = $groupList.Items | Where-Object { $_.Tag -eq $g.id } | Select-Object -First 1
            $members = @($g.members)
            if ($row.Checked -and $program.id -notin $members) { $members += $program.id }
            elseif (-not $row.Checked) { $members = @($members | Where-Object { $_ -ne $program.id }) }
            [pscustomobject]@{ id = $g.id; name = $g.name; members = $members }
        }
        $newProfiles = foreach ($p in $script:Profiles) {
            $row = $profileList.Items | Where-Object { $_.Tag -eq $p.id } | Select-Object -First 1
            $steps = @($p.steps)
            if ($row.Checked -and $program.id -notin @($steps | ForEach-Object { $_.programId })) {
                $steps += [pscustomobject]@{ programId = $program.id; delaySeconds = 0 }
            } elseif (-not $row.Checked) { $steps = @($steps | Where-Object { $_.programId -ne $program.id }) }
            [pscustomobject]@{ id = $p.id; name = $p.name; steps = $steps }
        }
        $state.result = [pscustomobject]@{ groups = @($newGroups | Where-Object { $null -ne $_ }); profiles = @($newProfiles | Where-Object { $null -ne $_ }) }
        $dialog.DialogResult = 'OK'; $dialog.Close()
    }
    $cancel = New-Button 'Cancel' { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel); $bottom.Controls.Add($save)
    $dialog.AcceptButton = $save; $dialog.CancelButton = $cancel
    $layout.Controls.Add($bottom,0,3); $layout.SetColumnSpan($bottom,2)
    try { try { Set-ControlTheme $dialog $script:Dark } catch {}
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.result } }
    finally { $dialog.Dispose() }
}
function Edit-Collection([bool]$isProfile,[bool]$isNew) {
    if ($script:Busy) { return }
    $existing = $null
    if (-not $isNew) {
        $existing = if ($isProfile) { Get-SelectedProfile } else { Get-SelectedGroup }
        if (-not $existing) { Show-Error 'Select a named group or profile first.'; return }
    }
    $script:DialogOpen = $true
    try { $new = Show-CollectionEditor $existing $isProfile } finally { $script:DialogOpen = $false }
    if (-not $new) { return }
    if ($isProfile) {
        $profiles = if ($isNew) { @($script:Profiles + $new) } else { @($script:Profiles | ForEach-Object { if ($_.id -eq $new.id) { $new } else { $_ } }) }
        [void](Commit-Config $script:Programs $script:Groups @($profiles) $script:TrayMode '' $new.id)
    } else {
        $groups = if ($isNew) { @($script:Groups + $new) } else { @($script:Groups | ForEach-Object { if ($_.id -eq $new.id) { $new } else { $_ } }) }
        [void](Commit-Config $script:Programs @($groups) $script:Profiles $script:TrayMode $new.id '')
    }
}
function Remove-Collection([bool]$isProfile) {
    if ($script:Busy) { return }
    $entry = if ($isProfile) { Get-SelectedProfile } else { Get-SelectedGroup }
    if (-not $entry) { Show-Error 'Select a named group or profile first.'; return }
    $script:DialogOpen = $true
    try { $answer = [Windows.Forms.MessageBox]::Show("Delete '$($entry.name)'? Its applications and other memberships will remain.",'Confirm deletion','YesNo','Question') } finally { $script:DialogOpen = $false }
    if ($answer -ne 'Yes') { return }
    if ($isProfile) {
        [void](Commit-Config $script:Programs $script:Groups @($script:Profiles | Where-Object { $_.id -ne $entry.id }) $script:TrayMode)
    } else {
        [void](Commit-Config $script:Programs @($script:Groups | Where-Object { $_.id -ne $entry.id }) $script:Profiles $script:TrayMode)
    }
}

# The queue uses a WinForms timer, not Start-Sleep, so the window and tray remain responsive.
function Set-QueueBusy([bool]$busy) {
    $script:Busy = $busy
    foreach ($panel in $script:EditPanels) { $panel.Enabled = -not $busy }
    $script:CancelButton.Enabled = $busy
    $script:RunCheckedButton.Enabled = -not $busy
    $script:RunAllButton.Enabled = -not $busy
    $script:RunProfileButton.Enabled = -not $busy
    $script:TrayRunAll.Enabled = -not $busy
    $script:TrayProfiles.Enabled = -not $busy
    $script:TrayCancel.Enabled = $busy
    $script:WatchdogCheck.Enabled = -not $busy
    $script:TrayWatchdog.Enabled = -not $busy
}
function Finish-Queue([bool]$cancelled) {
    if (-not $script:Queue) { return }
    $q = $script:Queue
    $script:Queue = $null
    Write-LaunchLog $(if ($cancelled) { 'QUEUE_CANCEL' } else { 'QUEUE_COMPLETE' }) $null
    $script:QueueTimer.Stop()
    Set-QueueBusy $false
    $prefix = if ($cancelled) { 'Cancelled' } else { 'Finished' }
    $script:Message.Text = "${prefix}: $($q.label) | $($q.started) launch requests, $($q.skipped) skipped, $($q.errors.Count) errors."
    Update-Status
    if ($q.errors.Count) {
        if ($script:Form.Visible) { Show-Error ($q.errors -join "`n`n") }
        else {
            $script:LastQueueErrors = $q.errors -join "`n`n"
            $script:Tray.ShowBalloonTip(4000,'Program Starter',"$($q.errors.Count) launch errors. Open Program Starter for details.",'Warning')
        }
    } elseif (-not $script:Form.Visible) {
        $script:Tray.ShowBalloonTip(3000,'Program Starter',$script:Message.Text,'Info')
    }
}
function Request-CancelQueue {
    if ($script:StopQueue) {
        if ($script:QueueTickActive) { $script:StopQueue.cancelRequested=$true } else { Finish-StopQueue $true }
        return
    }
    if (-not $script:Queue) { return }
    if ($script:QueueTickActive) {
        $script:Queue.cancelRequested = $true
        $script:Message.Text = 'Cancelling after the current launch request returns...'
    } else { Finish-Queue $true }
}
function Update-Queue {
    # Stop the timer AND guard against already queued/reentrant Tick events.
    # ShellExecute may pump Windows messages while a UAC prompt is active.
    if ($script:QueueTickActive -or -not $script:Queue) { return }
    $script:QueueTickActive = $true
    $script:QueueTimer.Stop()
    try {
        Invoke-QueueStep
        if ($script:Queue -and $script:Queue.cancelRequested) { Finish-Queue $true }
    } finally {
        $script:QueueTickActive = $false
        if ($script:Queue -and -not $script:Form.IsDisposed) { $script:QueueTimer.Start() }
    }
}
function Complete-QueueStep($q) {
    $q.index++; $q.due = $null; $q.dependencyDeadline = $null
    $q.readinessDeadline = $null; $q.phase = 'Gate'
    $script:Message.Text = "$($q.label): $($q.index)/$($q.steps.Count) processed."
    if ($q.cancelRequested) { Finish-Queue $true }
    elseif ($q.index -ge $q.steps.Count) { Finish-Queue $false }
}
function Invoke-QueueStep {
    $q = $script:Queue
    if (-not $q) { return }
    if ($q.index -ge $q.steps.Count) { Finish-Queue $false; return }
    $step = $q.steps[$q.index]
    $p = $step.program
    $policy = $p.launchPolicy
    try {
        # Once a launch has returned, this phase never calls Start-Program again.
        if ($q.phase -eq 'Readiness') {
            if (Test-ProgramReady $p) {
                Write-LaunchLog 'READY' $p
            } elseif ([datetime]::UtcNow -ge $q.readinessDeadline) {
                Write-LaunchLog 'READINESS_TIMEOUT' $p $policy.readinessMode
                $q.errors += "$($p.name): readiness check timed out; no automatic retry."
            } else {
                $remaining = [math]::Ceiling(($q.readinessDeadline - [datetime]::UtcNow).TotalSeconds)
                $script:Message.Text = "$($q.label): waiting for $($p.name) readiness ($remaining sec)"
                return
            }
            Complete-QueueStep $q
            return
        }
        if ($null -ne $q.due -and [datetime]::UtcNow -lt $q.due) {
            $remaining = [math]::Ceiling(($q.due - [datetime]::UtcNow).TotalSeconds)
            $script:Message.Text = "$($q.label): $($q.index + 1)/$($q.steps.Count) - $($p.name) in $remaining sec"
            return
        }
        $status = Get-LaunchProcessStatus $p
        if ($status -ne 'Not running') {
            $q.skipped++
            Write-LaunchLog ('SKIP_' + ($status.ToUpperInvariant() -replace ' ','_')) $p
            if ($status -in @('Path unknown','Invalid path')) { $q.errors += "$($p.name): skipped because its process path could not be verified." }
            elseif ($policy.waitForReadiness) {
                $q.phase = 'Readiness'
                $q.readinessDeadline = [datetime]::UtcNow.AddSeconds($policy.readinessTimeoutSeconds)
                Write-LaunchLog 'READINESS_WAIT' $p $policy.readinessMode
                return
            }
        } else {
            # Dependencies must already be ready; never launch an unselected app
            # or reorder the user's profile. Check again after its launch delay.
            $blocked = $null
            foreach ($id in $policy.dependencies) {
                $dependency = Get-ProgramById $id
                if (-not $dependency -or -not (Test-ProgramReady $dependency)) { $blocked = $id; break }
            }
            if ($blocked) {
                $dependencyName = if ($dependency) { $dependency.name } else { $blocked }
                if ($null -eq $q.dependencyDeadline) {
                    $q.dependencyDeadline = [datetime]::UtcNow.AddSeconds($policy.dependencyTimeoutSeconds)
                    Write-LaunchLog 'DEPENDENCY_WAIT' $p ('prerequisite: ' + $dependencyName)
                }
                if ([datetime]::UtcNow -ge $q.dependencyDeadline) {
                    Write-LaunchLog 'DEPENDENCY_TIMEOUT' $p ('prerequisite: ' + $dependencyName)
                    $q.errors += "$($p.name): prerequisite '$dependencyName' was not ready. Skipped."
                    $q.skipped++
                    Complete-QueueStep $q
                    return
                }
                $remaining = [math]::Ceiling(($q.dependencyDeadline - [datetime]::UtcNow).TotalSeconds)
                $script:Message.Text = "$($q.label): $($p.name) needs $dependencyName ($remaining sec)"
                return
            }
            if ($null -ne $q.dependencyDeadline) { Write-LaunchLog 'DEPENDENCIES_READY' $p }
            $q.dependencyDeadline = $null
            if ($null -eq $q.due) { $q.due = [datetime]::UtcNow.AddSeconds($step.delaySeconds) }
            if ([datetime]::UtcNow -lt $q.due) { return }
            Start-Program $p
            $q.started++
            $script:CheckedIds.Remove($p.id)
            foreach ($row in $script:List.Items) { if ($row.Tag.id -eq $p.id) { $row.Checked = $false } }
            if ($policy.waitForReadiness) {
                $q.phase = 'Readiness'
                $q.readinessDeadline = [datetime]::UtcNow.AddSeconds($policy.readinessTimeoutSeconds)
                Write-LaunchLog 'READINESS_WAIT' $p $policy.readinessMode
                return
            }
        }
    } catch {
        Write-LaunchLog 'STEP_ERROR' $p
        $q.errors += "$($p.name): $($_.Exception.Message)"
    }
    Complete-QueueStep $q
}
function Begin-Queue($steps,[string]$label) {
    if ($script:Busy) { return }
    $steps = @($steps | Where-Object { $null -ne $_ })
    if (-not $steps.Count) { $script:Message.Text = 'No applications selected.'; return }
    $script:Queue = @{ steps = $steps; label = $label; index = 0; due = $null; phase = 'Gate'; dependencyDeadline = $null; readinessDeadline = $null; cancelRequested = $false; started = 0; skipped = 0; errors = @() }
    Write-LaunchLog 'QUEUE_BEGIN' $null
    Set-QueueBusy $true
    Update-Queue
}
function Invoke-StartPrograms([bool]$checkedOnly,[bool]$allGroups = $false) {
    if ($script:Busy) { return }
    $programs = if ($allGroups) { $script:Programs } else { @(Get-VisiblePrograms) }
    $steps = foreach ($p in $programs) {
        if (-not $checkedOnly -or $script:CheckedIds.ContainsKey($p.id)) { [pscustomobject]@{ program = $p; delaySeconds = 0 } }
    }
    $label = if ($checkedOnly) { 'Checked programs (shown)' } elseif ($allGroups) { 'All configured programs' } else { 'Missing programs (shown)' }
    Begin-Queue @($steps) $label
}
function Invoke-Profile($launchProfile) {
    if ($script:Busy -or $script:DialogOpen) { return }
    if (-not $launchProfile) { Show-Error 'Select a launch profile first.'; return }
    $steps = foreach ($step in $launchProfile.steps) {
        $p = Get-ProgramById $step.programId
        if ($p) { [pscustomobject]@{ program = $p; delaySeconds = $step.delaySeconds } }
    }
    Begin-Queue @($steps) $launchProfile.name
}
function Show-MainWindow {
    if ($script:DialogOpen) { return }
    if ($script:Form.WindowState -eq 'Minimized') {
        $script:Form.WindowState = if ($script:LastWindowMaximized) { 'Maximized' } else { 'Normal' }
    }
    if (-not $script:Form.Visible) { $script:Form.Show() }
    $script:Form.Activate()
    if (-not $script:QueueTickActive) { Update-Status }
    if ($script:LastQueueErrors) {
        $errors = $script:LastQueueErrors
        $script:LastQueueErrors = $null
        Show-Error $errors
    }
}
function Hide-MainWindow {
    Capture-WindowPreferences
    Save-UiPreferences
    $script:Form.Hide()
    $script:Tray.ShowBalloonTip(2500,'Program Starter','Still monitoring in the system tray. Double-click the tray icon to reopen.','Info')
}
function Update-TrayProfiles {
    foreach ($old in @($script:TrayProfiles.DropDownItems)) { $old.Dispose() }
    $script:TrayProfiles.DropDownItems.Clear()
    foreach ($p in $script:Profiles) {
        $item = New-Object Windows.Forms.ToolStripMenuItem($p.name)
        $item.Tag = $p.id
        $item.Add_Click({
            param($sender,$eventArgs)
            $selected = $script:Profiles | Where-Object { $_.id -eq $sender.Tag } | Select-Object -First 1
            if ($selected) { Invoke-Profile $selected }
        })
        [void]$script:TrayProfiles.DropDownItems.Add($item)
    }
    if ($script:Profiles.Count -eq 0) {
        $empty = New-Object Windows.Forms.ToolStripMenuItem('(No profiles configured)')
        $empty.Enabled = $false
        [void]$script:TrayProfiles.DropDownItems.Add($empty)
    }
    try { Set-MenuTheme $script:TrayProfiles.DropDown $script:Dark } catch {}
}

function Report-AutomationError([string]$message) {
    $script:Message.Text = $message
    if (-not $script:Form.Visible) {
        $script:Tray.ShowBalloonTip(4500,'Program Starter',$message,'Warning')
    }
}
function Invoke-AutomationCommand($spec,$selection) {
    if ($spec.action -eq 'restart-exit') {
        Write-LaunchLog 'INSTANCE_RESTART_EXIT' $null
        $script:WatchdogEnabled=$false
        $script:ExitRequested=$true
        $script:Form.Close()
        return
    }
    if ($spec.action -eq 'open') { Show-MainWindow; return }
    if ($spec.action -eq 'hidden') { return }
    if ($spec.action -eq 'run') { Begin-Queue $selection.steps $selection.label }
}
function Receive-AutomationCommand {
    if ($script:MailboxActive -or $script:QueueTickActive -or $script:ExitRequested) { return }
    if (-not (Test-Path -LiteralPath $script:MailboxDir -PathType Container)) { return }
    $script:MailboxActive = $true
    try {
        $file = Get-ChildItem -LiteralPath $script:MailboxDir -Filter 'request-*.json' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^request-[0-9a-f]{32}\.json$' } | Sort-Object LastWriteTimeUtc | Select-Object -First 1
        if (-not $file -or $file.Name -notmatch '^request-([0-9a-f]{32})\.json$') { return }
        $id = $file.Name.Substring(8,32)
        $claimed = Join-Path $script:MailboxDir "processing-$id.json"
        $responsePath = Join-Path $script:MailboxDir "response-$id.json"
        try { [IO.File]::Move($file.FullName,$claimed) } catch { return }
        $response = @{ id=$id; accepted=$false; message='' }
        $spec = $null; $selection = $null
        try {
            if ((Get-Item -LiteralPath $claimed).Length -gt 16384) { throw 'Command request too large.' }
            $raw = Get-Content -LiteralPath $claimed -Raw -Encoding UTF8 | ConvertFrom-Json
            $spec = Confirm-MailboxRequest $raw $id ([datetime]::UtcNow)
            if ($spec.action -eq 'restart-exit' -and -not (Test-InstanceRestartAllowed $script:Busy $script:DialogOpen $script:Pending ([datetime]::Now))) {
                throw 'Cannot restart while a queue, dialog or startup grace period is active. Wait, then try again.'
            }
            if ($spec.action -eq 'open' -and $script:DialogOpen) { throw 'A Program Starter dialog is open. Close it before opening the main window.' }
            if ($spec.action -eq 'run') {
                if ($script:Busy -or $script:DialogOpen) { throw 'Program Starter is busy. Wait for the current queue or dialog to finish.' }
                $selection = Resolve-CommandSteps (New-Config $script:Programs $script:Groups $script:Profiles $script:TrayMode) $spec
                if (-not $selection.steps.Count) { throw 'The requested group or profile contains no applications.' }
            }
            $response.accepted = $true
            $response.message = if ($spec.action -eq 'run') { "Accepted: $($selection.label). Launch results appear in Program Starter." } else { 'Existing Program Starter instance acknowledged.' }
        } catch { $response.message = $_.Exception.Message }
        try {
            # Acknowledgement precedes launch dispatch, which can block on UAC.
            # If acknowledgement fails, do NOT execute the request.
            Write-MailboxJson $responsePath $response
        } catch {
            Report-AutomationError ('Could not acknowledge command: ' + $_.Exception.Message)
            return
        } finally { try { [IO.File]::Delete($claimed) } catch {} }
        if ($response.accepted) {
            try { Invoke-AutomationCommand $spec $selection }
            catch { Report-AutomationError $_.Exception.Message }
        } elseif ($response.message -ne 'Command request expired.') {
            Report-AutomationError $response.message
        }
    } finally { $script:MailboxActive = $false }
}
function Create-ProfileDesktopShortcut($launchProfile) {
    if (-not $launchProfile) { Show-Error 'Select a launch profile first.'; return }
    try {
        $desktop = [Environment]::GetFolderPath('DesktopDirectory')
        if (-not $desktop -or -not [IO.Directory]::Exists($desktop)) { throw 'Your Desktop directory is unavailable.' }
        $base = Get-SafeShortcutName $launchProfile.name
        $path = Join-Path $desktop ($base+'.lnk')
        $number = 2
        while ([IO.File]::Exists($path)) { $path = Join-Path $desktop ($base+" ($number).lnk"); $number++ }
        New-ProgramStarterShortcut $path $launchProfile.id
        [void][Windows.Forms.MessageBox]::Show("Shortcut created on your Desktop:`n$([IO.Path]::GetFileName($path))`n`nIt will launch the selected profile, using the running tray instance if available.",'Profile shortcut','OK','Information')
    } catch { Show-Error $_.Exception.Message }
}
function Get-StartupDescription {
    try {
        $path = Get-StartupShortcutPath
        if (Test-OwnStartupShortcut $path) { return 'Windows login: shortcut installed (tray only)' }
        if ([IO.File]::Exists($path)) { return 'Windows login: shortcut name is occupied' }
        return 'Windows login: disabled'
    } catch { return ('Windows login: unavailable - ' + $_.Exception.Message) }
}
function Set-LoginStartup([bool]$enable) {
    try {
        $path = Get-StartupShortcutPath
        if ([IO.File]::Exists($path) -and -not (Test-OwnStartupShortcut $path)) {
            throw 'The startup shortcut name is occupied by an unrelated shortcut. It was not changed.'
        }
        if ($enable) {
            if ([Windows.Forms.MessageBox]::Show('Start Program Starter in your system tray each time you log into Windows? No launch profile will run automatically.','Enable Windows startup','YesNo','Question') -ne 'Yes') { return }
            New-ProgramStarterShortcut $path
        } elseif ([IO.File]::Exists($path)) {
            if ([Windows.Forms.MessageBox]::Show('Remove the Program Starter login shortcut? This will not close the running utility.','Disable Windows startup','YesNo','Question') -ne 'Yes') { return }
            [IO.File]::Delete($path)
        }
    } catch { Show-Error $_.Exception.Message }
}
function Show-ExportConfiguration($owner) {
    $picker = New-Object Windows.Forms.SaveFileDialog
    $picker.Title = 'Export Program Starter configuration'
    $picker.Filter = 'JSON configuration (*.json)|*.json'
    $picker.FileName = 'ProgramStarter-configuration.json'
    $picker.DefaultExt='json'; $picker.AddExtension=$true; $picker.OverwritePrompt=$true
    try {
        if ($picker.ShowDialog($owner) -ne 'OK') { return }
        $full = [IO.Path]::GetFullPath($picker.FileName)
        if ($full -ieq [IO.Path]::GetFullPath($script:ConfigPath) -or $full -ieq [IO.Path]::GetFullPath($script:UiPath)) {
            throw 'Choose a destination outside the active configuration/preferences files.'
        }
        Export-PortableConfig (New-Config $script:Programs $script:Groups $script:Profiles $script:TrayMode) $full
        [void][Windows.Forms.MessageBox]::Show("Configuration exported.`n`nIt may contain private paths and command-line arguments. Keep it secure.",'Export configuration','OK','Information')
    } catch { Show-Error $_.Exception.Message }
    finally { $picker.Dispose() }
}
function Show-ImportConfiguration($owner) {
    $picker = New-Object Windows.Forms.OpenFileDialog
    $picker.Title = 'Import Program Starter configuration'
    $picker.Filter = 'JSON configuration (*.json;*.bak)|*.json;*.bak|All files (*.*)|*.*'
    try {
        if ($picker.ShowDialog($owner) -ne 'OK') { return $false }
        $imported = Read-PortableConfig $picker.FileName
        $prompt = "Replace your current configuration with $($imported.programs.Count) programs, $($imported.groups.Count) groups and $($imported.profiles.Count) profiles?`n`nA pre-import backup will be created. Importing does not start anything. Only import files you trust; review their starter paths and arguments before launching."
        if ([Windows.Forms.MessageBox]::Show($prompt,'Import configuration','YesNo','Warning') -ne 'Yes') { return $false }
        $backup = New-ImportBackup
        $ok = Commit-Config $imported.programs $imported.groups $imported.profiles $imported.settings.trayMode
        if ($ok) {
            $script:Message.Text = 'Configuration imported. Review paths before launching.'
            $details = if ($backup) { "Backup:`n$backup" } else { 'There was no previous configuration file.' }
            [void][Windows.Forms.MessageBox]::Show("Import complete.`n`n$details",'Import configuration','OK','Information')
        }
        return [bool]$ok
    } catch { Show-Error $_.Exception.Message; return $false }
    finally { $picker.Dispose() }
}
function Show-AutomationSettings {
    if ($script:Busy -or $script:DialogOpen) { return }
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text='Automation and integration'
    $dialog.Size=New-Object Drawing.Size(720,490)
    $dialog.MinimumSize=New-Object Drawing.Size(640,460)
    $dialog.StartPosition='CenterParent'; $dialog.Font=$script:Form.Font
    $layout=New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock='Fill'; $layout.Padding=New-Object Windows.Forms.Padding(14)
    $layout.ColumnCount=1; $layout.RowCount=8
    foreach ($style in @('AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','Percent','AutoSize')) {
        if ($style -eq 'Percent') { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
        else { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
    }
    $dialog.Controls.Add($layout)
    $heading=New-Label 'Desktop profile shortcuts'
    $heading.Font=New-Object Drawing.Font('Segoe UI',12,[Drawing.FontStyle]::Bold)
    $layout.Controls.Add($heading,0,0)
    $profileRow=New-Flow
    $combo=New-Combo; $combo.Width=290
    foreach ($p in $script:Profiles) { [void]$combo.Items.Add($p.name) }
    if ($combo.Items.Count) { $combo.SelectedIndex=0 }
    $profileRow.Controls.Add($combo)
    $create=New-Button 'Create Desktop shortcut' {
        if ($combo.SelectedIndex -ge 0) { Create-ProfileDesktopShortcut $script:Profiles[$combo.SelectedIndex] }
    }
    $create.Enabled=($combo.Items.Count -gt 0)
    $profileRow.Controls.Add($create)
    $layout.Controls.Add($profileRow,0,1)
    $loginTitle=New-Label 'Windows login startup'
    $loginTitle.Font=New-Object Drawing.Font('Segoe UI',12,[Drawing.FontStyle]::Bold)
    $layout.Controls.Add($loginTitle,0,2)
    $startup=New-Label (Get-StartupDescription)
    $layout.Controls.Add($startup,0,3)
    $loginRow=New-Flow
    $loginRow.Controls.Add((New-Button 'Enable / update login shortcut' { Set-LoginStartup $true; $startup.Text=Get-StartupDescription }))
    $loginRow.Controls.Add((New-Button 'Disable login startup' { Set-LoginStartup $false; $startup.Text=Get-StartupDescription }))
    $layout.Controls.Add($loginRow,0,4)
    $transfer=New-Flow
    $transfer.Controls.Add((New-Button 'Export configuration...' { Show-ExportConfiguration $dialog }))
    $transfer.Controls.Add((New-Button 'Import configuration...' {
        if (Show-ImportConfiguration $dialog) { $dialog.Close() }
    }))
    $layout.Controls.Add($transfer,0,5)
    $layout.Controls.Add((New-Label "Login startup opens the tray only; it never launches a profile by itself.`nUse CLI options and desktop shortcuts to launch named profiles or groups.`nExport includes programs, groups, profiles and saved tray preference."),0,6)
    $bottom=New-Flow; $bottom.FlowDirection='RightToLeft'
    $close=New-Button 'Close' { $dialog.Close() }
    $bottom.Controls.Add($close); $dialog.CancelButton=$close
    $layout.Controls.Add($bottom,0,7)
    $script:DialogOpen=$true
    try {
        try { Set-ControlTheme $dialog $script:Dark } catch {}
        [void]$dialog.ShowDialog($script:Form)
    } finally { $script:DialogOpen=$false; $dialog.Dispose() }
}

$script:Migrated = $false
$script:LastQueueErrors = $null
$script:DialogOpen = $false
# A second instance could otherwise edit the same configuration or start duplicate apps.
$script:Mutex = [System.Threading.Mutex]::new($false,'Local\ProgramStarter-v2')
$ownsMutex = $false
try { $ownsMutex = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }
if (-not $ownsMutex) {
    try {
        $restart = $false
        if ($RestartIfRunning) {
            $answer = [Windows.Forms.MessageBox]::Show("Program Starter is already running.`n`nExit the existing instance and restart Program Starter? Managed applications will stay running.`n`nYes: restart. No: leave the existing instance running. Cancel: do nothing.",'Restart Program Starter','YesNoCancel','Question')
            if ($answer -eq 'Cancel') { $script:Mutex.Dispose(); exit 0 }
            $restart = $answer -eq 'Yes'
        }
        if ($restart) {
            # The old instance may have exited while the prompt was displayed.
            try { $ownsMutex=$script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $ownsMutex=$true }
            if (-not $ownsMutex) {
                $exitSpec=[pscustomobject]@{action='restart-exit';scope='all';target=''}
                $reply=Send-MailboxCommand $exitSpec
                if (-not $reply.accepted) {
                    if ($reply.message -ne 'Unsupported command request.') { throw $reply.message }
                    # v2.2/v2.3 reject the new command. Never force-stop a PowerShell host.
                    $answer=[Windows.Forms.MessageBox]::Show("The running version does not support automatic shutdown.`n`nExit it using its tray menu, then click OK to continue. Cancel leaves it untouched.",'Upgrade Program Starter','OKCancel','Information')
                    if ($answer -ne 'OK') { $script:Mutex.Dispose(); exit 0 }
                }
                try { $ownsMutex=$script:Mutex.WaitOne(30000) } catch [System.Threading.AbandonedMutexException] { $ownsMutex=$true }
                if (-not $ownsMutex) { throw 'The existing instance did not exit in time. No second instance was started.' }
            }
        } else {
            $reply = Send-MailboxCommand $script:CommandSpec
            if (-not $reply.accepted) { throw $reply.message }
            Write-Host $reply.message
            $script:Mutex.Dispose()
            exit 0
        }
    } catch {
        if ($ownsMutex) { $script:Mutex.ReleaseMutex() }
        $script:Mutex.Dispose()
        Write-Error $_.Exception.Message -ErrorAction Continue
        if ($RestartIfRunning -or $StartHidden -or $script:CommandSpec.action -eq 'open') { Show-Error $_.Exception.Message }
        exit 1
    }
}

try {
    $config = Load-Config
    $script:Programs = @($config.programs)
    $script:Groups = @($config.groups)
    $script:Profiles = @($config.profiles)
    $script:TrayMode = $config.settings.trayMode
    try { Clear-OldMailboxFiles } catch {}
} catch {
    Show-Error ("Cannot read or migrate the saved configuration. Check the configuration and backup files.`n`n$script:ConfigPath`n`n" + $_.Exception.Message)
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
    exit 1
}

$script:InitialSelection = $null
try {
    if ($script:CommandSpec.action -eq 'run') {
        $script:InitialSelection = Resolve-CommandSteps $config $script:CommandSpec
        if (-not $script:InitialSelection.steps.Count) { throw 'The requested group or profile contains no applications.' }
    }
} catch {
    Write-Error $_.Exception.Message -ErrorAction Continue
    if ($StartHidden) { Show-Error $_.Exception.Message }
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
    exit 1
}
$script:Ui = Read-UiPreferences
$script:ColumnDefinitions = @(Get-ColumnDefinitions)
$script:Form = New-Object Windows.Forms.Form
$script:Form.Text = 'Program Starter 2.4.1'
$script:Form.Size = New-Object Drawing.Size(1240,780)
$script:Form.MinimumSize = New-Object Drawing.Size(790,620)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.Font = New-Object Drawing.Font('Segoe UI',10)
$script:Form.AutoScaleMode = 'Dpi'
$script:Form.Icon = [Drawing.SystemIcons]::Application
Restore-WindowPreferences
if ($StartHidden) { $script:Form.Opacity=0; $script:Form.ShowInTaskbar=$false }

$main = New-Object Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'; $main.Padding = New-Object Windows.Forms.Padding(12)
$main.ColumnCount = 1; $main.RowCount = 11
foreach ($style in @('AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','Percent','AutoSize','AutoSize','AutoSize')) {
    if ($style -eq 'Percent') { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
    else { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
}
$script:Form.Controls.Add($main)
$title = New-Label 'Program Starter 2.4.1'
$title.Font = New-Object Drawing.Font('Segoe UI',18,[Drawing.FontStyle]::Bold)
$main.Controls.Add($title,0,0)
$main.Controls.Add((New-Label 'Groups, search and status filter the list. Launch profiles always use their own order and membership.'),0,1)

$groupPanel = New-Flow
$groupPanel.Controls.Add((New-Label 'Program group:'))
$script:GroupCombo = New-Combo
$groupPanel.Controls.Add($script:GroupCombo)
$groupPanel.Controls.Add((New-Button 'New group...' { Edit-Collection $false $true }))
$groupPanel.Controls.Add((New-Button 'Edit group...' { Edit-Collection $false $false }))
$groupPanel.Controls.Add((New-Button 'Delete group' { Remove-Collection $false }))
$main.Controls.Add($groupPanel,0,2)

$profilePanel = New-Flow
$profilePanel.Controls.Add((New-Label 'Launch profile:'))
$script:ProfileCombo = New-Combo
$profilePanel.Controls.Add($script:ProfileCombo)
$script:RunProfileButton = New-Button 'Run profile' { Invoke-Profile (Get-SelectedProfile) }
$profilePanel.Controls.Add($script:RunProfileButton)
$profilePanel.Controls.Add((New-Button 'Stop profile...' { Stop-SelectedProfile }))
$profilePanel.Controls.Add((New-Button 'New profile...' { Edit-Collection $true $true }))
$profilePanel.Controls.Add((New-Button 'Edit profile...' { Edit-Collection $true $false }))
$profilePanel.Controls.Add((New-Button 'Delete profile' { Remove-Collection $true }))
$main.Controls.Add($profilePanel,0,3)

$filterPanel = New-Flow
$filterPanel.Controls.Add((New-Label 'Search:'))
$script:SearchBox = New-Object Windows.Forms.TextBox
$script:SearchBox.Width = 260
$filterPanel.Controls.Add($script:SearchBox)
$filterPanel.Controls.Add((New-Button 'Clear' { $script:SearchBox.Clear(); $script:StatusCombo.SelectedIndex=0 }))
$filterPanel.Controls.Add((New-Label 'Status:'))
$script:StatusCombo = New-Combo
$script:StatusCombo.Width = 145
foreach ($status in @('All statuses','Running','Not running','Starting','Uncertain')) { [void]$script:StatusCombo.Items.Add($status) }
$script:StatusCombo.SelectedIndex=0
$filterPanel.Controls.Add($script:StatusCombo)
$main.Controls.Add($filterPanel,0,4)

$viewPanel = New-Flow
$viewPanel.Controls.Add((New-Label 'Appearance:'))
$script:ThemeCombo = New-Combo; $script:ThemeCombo.Width=115
foreach ($theme in @('System','Light','Dark')) { [void]$script:ThemeCombo.Items.Add($theme) }
$script:ThemeCombo.SelectedItem=$script:Ui.theme
$viewPanel.Controls.Add($script:ThemeCombo)
$script:GroupStatusCheck = New-Object Windows.Forms.CheckBox
$script:GroupStatusCheck.Text='Group by status'
$script:GroupStatusCheck.AutoSize=$true
$script:GroupStatusCheck.Checked=$script:Ui.groupByStatus
$script:GroupStatusCheck.Padding=New-Object Windows.Forms.Padding(4,7,4,4)
$viewPanel.Controls.Add($script:GroupStatusCheck)
$viewPanel.Controls.Add((New-Button 'Columns...' { Show-ColumnEditor }))
$viewPanel.Controls.Add((New-Button 'Reset view' { Reset-ViewPreferences }))
$main.Controls.Add($viewPanel,0,5)

$actions = New-Flow
$script:RunCheckedButton = New-Button 'Run checked (shown)' { Invoke-StartPrograms $true }
$script:RunAllButton = New-Button 'Run missing (shown)' { Invoke-StartPrograms $false }
$actions.Controls.Add($script:RunCheckedButton)
$actions.Controls.Add($script:RunAllButton)
$actions.Controls.Add((New-Button 'Tick missing' {
    if (-not $script:QueueTickActive) { Update-Status }
    foreach ($item in $script:List.Items) { $item.Checked = ($item.SubItems[1].Text -eq 'Not running') }
}))
$actions.Controls.Add((New-Button 'Untick all shown' { foreach ($item in $script:List.Items) { $item.Checked = $false } }))
$actions.Controls.Add((New-Button 'Refresh' { if (-not $script:QueueTickActive) { Update-Status } }))
$script:CancelButton = New-Button 'Cancel current queue' { Request-CancelQueue }
$script:CancelButton.Enabled = $false
$actions.Controls.Add($script:CancelButton)
$main.Controls.Add($actions,0,6)

$script:List = New-ListView
$script:List.CheckBoxes = $true
$script:List.ShowItemToolTips = $true
$script:ImageList = New-Object Windows.Forms.ImageList
$script:ImageList.ColorDepth = 'Depth32Bit'
$script:ImageList.ImageSize = New-Object Drawing.Size(20,20)
$null = $script:ImageList.Handle
$script:ImageList.Images.Add('default',[Drawing.SystemIcons]::Application)
$script:List.SmallImageList = $script:ImageList
foreach ($d in $script:ColumnDefinitions) { [void]$script:List.Columns.Add($d.title,$d.width) }
$script:StatusGroups = @{}
$script:List.ShowGroups = $false
Apply-Columns
$script:List.Add_ColumnClick({
    param($sender,$e)
    $key=$script:ColumnDefinitions[$e.Column].key
    if ($script:Ui.sortKey -eq $key) { $script:Ui.descending = -not $script:Ui.descending }
    else { $script:Ui.sortKey=$key; $script:Ui.descending=$false }
    Apply-Columns
    Sync-List
    Save-UiPreferences
})
$script:List.Add_ColumnWidthChanging({
    param($sender,$e)
    if ($script:ApplyingColumns) { return }
    $pref=$script:Ui.columns[$script:ColumnDefinitions[$e.ColumnIndex].key]
    if (-not $pref.visible) { $e.NewWidth=0; $e.Cancel=$true }
    elseif ($e.NewWidth -lt 45) { $e.NewWidth=45; $e.Cancel=$true }
    elseif ($e.NewWidth -gt 3000) { $e.NewWidth=3000; $e.Cancel=$true }
})
$script:List.Add_ColumnWidthChanged({
    param($sender,$e)
    if ($script:ApplyingColumns) { return }
    $pref=$script:Ui.columns[$script:ColumnDefinitions[$e.ColumnIndex].key]
    if ($pref.visible) { $pref.width=[Math]::Max(45,$script:List.Columns[$e.ColumnIndex].Width) }
})
$script:List.Add_ItemChecked({
    param($sender,$e)
    if ($script:RebuildingList -or -not $e.Item.Tag) { return }
    if ($e.Item.Checked) { $script:CheckedIds[$e.Item.Tag.id] = $true }
    else { $script:CheckedIds.Remove($e.Item.Tag.id) }
    Update-ViewSummary
})
$main.Controls.Add($script:List,0,7)
$script:GroupCombo.Add_SelectedIndexChanged({ if (-not $script:RefreshingFilters) { Sync-List } })
$script:SearchBox.Add_TextChanged({ Sync-List })
$script:StatusCombo.Add_SelectedIndexChanged({ Sync-List })
$script:ThemeCombo.Add_SelectedIndexChanged({
    $script:Ui.theme=[string]$script:ThemeCombo.SelectedItem
    try {
        Sync-List -Force -ThemeChanged
        Save-UiPreferences
    } catch {
        Write-LaunchLog 'UI_THEME_ERROR' $null $_.Exception.Message
        Show-Error ("Could not update appearance: " + $_.Exception.Message)
    }
})
$script:GroupStatusCheck.Add_CheckedChanged({
    $script:Ui.groupByStatus=$script:GroupStatusCheck.Checked
    try {
        Sync-List -Force
        Save-UiPreferences
    } catch {
        Write-LaunchLog 'UI_GROUP_ERROR' $null $_.Exception.Message
        Show-Error ("Could not update status grouping: " + $_.Exception.Message)
    }
})

$configuration = New-Flow
$configuration.Controls.Add((New-Button 'Add manually...' {
    $script:DialogOpen = $true
    try { $new = Show-ProgramEditor $null $null; if ($new) { Commit-Programs @($script:Programs + $new) } }
    finally { $script:DialogOpen = $false }
}))
$configuration.Controls.Add((New-Button 'Discover processes...' {
    $script:DialogOpen = $true
    try {
        $found = Show-ProcessPicker
        if ($found) {
            $new = Show-ProgramEditor $null $found
            if ($new) { Commit-Programs @($script:Programs + $new) }
        }
    } finally { $script:DialogOpen = $false }
}))
$edit = {
    if ($script:Busy) { return }
    $script:DialogOpen = $true
    try {
        $old = Get-SelectedProgram
        if ($old) {
            $new = Show-ProgramEditor $old $null
            if ($new) { Commit-Programs @($script:Programs | ForEach-Object { if ($_.id -eq $old.id) { $new } else { $_ } }) }
        }
    } finally { $script:DialogOpen = $false }
}
$script:EditProgramButton = New-Button 'Edit selected...' $edit
$configuration.Controls.Add($script:EditProgramButton)
$configuration.Controls.Add((New-Button 'Launch policy...' { Edit-LaunchPolicy }))
$configuration.Controls.Add((New-Button 'Lifecycle...' { Show-LifecycleEditor }))
$script:List.Add_DoubleClick($edit)
$script:MembershipButton = New-Button 'Memberships...' {
    $old = Get-SelectedProgram
    if ($old) {
        $script:DialogOpen = $true
        try {
            $new = Show-MembershipEditor $old
            if ($new) { [void](Commit-Config $script:Programs $new.groups $new.profiles $script:TrayMode) }
        } finally { $script:DialogOpen = $false }
    }
}
$configuration.Controls.Add($script:MembershipButton)
$script:RemoveProgramButton = New-Button 'Remove selected' {
    $old = Get-SelectedProgram
    if ($old) {
        $script:DialogOpen = $true
        try {
            if ([Windows.Forms.MessageBox]::Show("Remove '$($old.name)' from the list, all memberships and launch dependencies? This will not stop or uninstall it.",'Remove program','YesNo','Question') -eq 'Yes') {
                Commit-Programs @($script:Programs | Where-Object { $_.id -ne $old.id })
            }
        } finally { $script:DialogOpen = $false }
    }
}
$configuration.Controls.Add($script:RemoveProgramButton)
$configuration.Controls.Add((New-Button 'Automation...' { Show-AutomationSettings }))
$configuration.Controls.Add((New-Button 'Open config folder' {
    try { [void][IO.Directory]::CreateDirectory($script:ConfigDir); Start-Process explorer.exe -ArgumentList ('"' + $script:ConfigDir + '"') }
    catch { Show-Error $_.Exception.Message }
}))
$main.Controls.Add($configuration,0,8)

$script:RowMenu = New-Object Windows.Forms.ContextMenuStrip
$runRow = New-Object Windows.Forms.ToolStripMenuItem('Run selected (if missing)')
$runRow.Add_Click({
    if ($script:Busy -or $script:DialogOpen -or $script:List.SelectedItems.Count -ne 1) { return }
    $p = $script:List.SelectedItems[0].Tag
    Begin-Queue @([pscustomobject]@{ program=$p; delaySeconds=0 }) $p.name
})
$stopRow=New-Object Windows.Forms.ToolStripMenuItem('Stop selected...')
$stopRow.Add_Click({ Stop-SelectedApplication $false })
$restartRow=New-Object Windows.Forms.ToolStripMenuItem('Restart selected...')
$restartRow.Add_Click({ Stop-SelectedApplication $true })
$lifecycleRow=New-Object Windows.Forms.ToolStripMenuItem('Lifecycle policy...')
$lifecycleRow.Add_Click({ Show-LifecycleEditor })
$tickRow = New-Object Windows.Forms.ToolStripMenuItem('Toggle checkbox')
$tickRow.Add_Click({ if ($script:List.SelectedItems.Count -eq 1) { $r=$script:List.SelectedItems[0]; $r.Checked = -not $r.Checked } })
$editRow = New-Object Windows.Forms.ToolStripMenuItem('Edit application...')
$editRow.Add_Click({ if (-not $script:Busy) { $script:EditProgramButton.PerformClick() } })
$policyRow = New-Object Windows.Forms.ToolStripMenuItem('Launch policy...')
$policyRow.Add_Click({ Edit-LaunchPolicy })
$membershipRow = New-Object Windows.Forms.ToolStripMenuItem('Memberships...')
$membershipRow.Add_Click({ if (-not $script:Busy) { $script:MembershipButton.PerformClick() } })
$removeRow = New-Object Windows.Forms.ToolStripMenuItem('Remove application...')
$removeRow.Add_Click({ if (-not $script:Busy) { $script:RemoveProgramButton.PerformClick() } })
$copyStarter = New-Object Windows.Forms.ToolStripMenuItem('Copy starter path')
$copyStarter.Add_Click({
    if ($script:List.SelectedItems.Count -eq 1) {
        try { [Windows.Forms.Clipboard]::SetText([string]$script:List.SelectedItems[0].Tag.starter) } catch { Show-Error $_.Exception.Message }
    }
})
$copyMonitor = New-Object Windows.Forms.ToolStripMenuItem('Copy monitored path')
$copyMonitor.Add_Click({
    if ($script:List.SelectedItems.Count -eq 1) {
        $path=[string]$script:List.SelectedItems[0].Tag.processPath
        if ($path) { try { [Windows.Forms.Clipboard]::SetText($path) } catch { Show-Error $_.Exception.Message } }
    }
})
foreach ($item in @($runRow,$stopRow,$restartRow,$tickRow,(New-Object Windows.Forms.ToolStripSeparator),$editRow,$policyRow,$lifecycleRow,$membershipRow,$removeRow,(New-Object Windows.Forms.ToolStripSeparator),$copyStarter,$copyMonitor)) {
    [void]$script:RowMenu.Items.Add($item)
}
$script:List.ContextMenuStrip=$script:RowMenu
$script:List.Add_MouseDown({
    param($sender,$e)
    if ($e.Button -eq 'Right') {
        $hit=$script:List.GetItemAt($e.X,$e.Y)
        foreach ($selected in @($script:List.SelectedItems)) { $selected.Selected=$false }
        if ($hit) { $hit.Selected=$true; $hit.Focused=$true }
    }
})
$script:RowMenu.Add_Opening({
    param($sender,$e)
    if ($script:List.SelectedItems.Count -ne 1) { $e.Cancel=$true; return }
    $row=$script:List.SelectedItems[0]
    $runRow.Enabled=(-not $script:Busy -and $row.SubItems[1].Text -eq 'Not running')
    foreach ($item in @($editRow,$policyRow,$lifecycleRow,$membershipRow,$removeRow)) { $item.Enabled=-not $script:Busy }
    $copyMonitor.Enabled=[bool]$row.Tag.processPath
    $stopRow.Enabled=$restartRow.Enabled=(-not $script:Busy -and $row.SubItems[1].Text -eq 'Running' -and [bool]$row.Tag.processPath)
})

$trayPanel = New-Flow
$script:TrayCheck = New-Object Windows.Forms.CheckBox
$script:TrayCheck.Text = 'Minimize and close to system tray'
$script:TrayCheck.AutoSize = $true; $script:TrayCheck.Padding = New-Object Windows.Forms.Padding(4,7,4,4)
$trayPanel.Controls.Add($script:TrayCheck)
$script:WatchdogCheck=New-Object Windows.Forms.CheckBox
$script:WatchdogCheck.Text='Watchdog (this session)'
$script:WatchdogCheck.AutoSize=$true
$script:WatchdogCheck.Padding=New-Object Windows.Forms.Padding(4,7,4,4)
$script:WatchdogCheck.Add_CheckedChanged({
    $script:WatchdogEnabled=$script:WatchdogCheck.Checked
    $script:WatchdogStates=@{}
    if ($script:TrayWatchdog) { $script:TrayWatchdog.Checked=$script:WatchdogEnabled }
    Write-LaunchLog $(if ($script:WatchdogEnabled) {'WATCHDOG_ENABLED'} else {'WATCHDOG_PAUSED'}) $null
})
$trayPanel.Controls.Add($script:WatchdogCheck)
$trayPanel.Controls.Add((New-Button 'Launch history...' { Show-LaunchHistory }))
$trayPanel.Controls.Add((New-Button 'Hide to tray' { Hide-MainWindow }))
$trayPanel.Controls.Add((New-Button 'Exit program' { $script:ExitRequested = $true; $script:Form.Close() }))
$script:TrayCheck.Add_CheckedChanged({
    if ($script:RefreshingFilters) { return }
    $ok = Commit-Config $script:Programs $script:Groups $script:Profiles $script:TrayCheck.Checked
    if (-not $ok) {
        $script:RefreshingFilters = $true
        try { $script:TrayCheck.Checked = $script:TrayMode } finally { $script:RefreshingFilters = $false }
    }
})
$main.Controls.Add($trayPanel,0,9)

$footer = New-Flow
$footer.FlowDirection = 'TopDown'; $footer.WrapContents = $false
$script:Summary = New-Label ''
$script:Message = New-Label 'Ready. Select a group, tick applications or create and run a launch profile.'
$footer.Controls.Add($script:Summary); $footer.Controls.Add($script:Message)
$main.Controls.Add($footer,0,10)

# Tray icon is available even when the optional minimize/close behaviour is disabled.
$script:Tray = New-Object Windows.Forms.NotifyIcon
$script:Tray.Icon = [Drawing.SystemIcons]::Application
$script:Tray.Text = 'Program Starter'
$script:TrayMenu = New-Object Windows.Forms.ContextMenuStrip
$openItem = New-Object Windows.Forms.ToolStripMenuItem('Open Program Starter')
$openItem.Add_Click({ Show-MainWindow })
$script:TrayRunAll = New-Object Windows.Forms.ToolStripMenuItem('Run missing (all groups)')
$script:TrayRunAll.Add_Click({ if (-not $script:DialogOpen) { Invoke-StartPrograms $false $true } })
$script:TrayProfiles = New-Object Windows.Forms.ToolStripMenuItem('Run launch profile')
$script:TrayCancel = New-Object Windows.Forms.ToolStripMenuItem('Cancel current queue')
$script:TrayCancel.Enabled = $false
$script:TrayCancel.Add_Click({ Request-CancelQueue })
$script:TrayWatchdog=New-Object Windows.Forms.ToolStripMenuItem('Watchdog (this session)')
$script:TrayWatchdog.Add_Click({ if (-not $script:Busy -and -not $script:DialogOpen) { $script:WatchdogCheck.Checked=-not $script:WatchdogCheck.Checked } })
$exitItem = New-Object Windows.Forms.ToolStripMenuItem('Exit')
$exitItem.Add_Click({ if (-not $script:DialogOpen) { $script:ExitRequested = $true; $script:Form.Close() } })
foreach ($item in @($openItem,$script:TrayRunAll,$script:TrayProfiles,$script:TrayCancel,$script:TrayWatchdog,$exitItem)) {
    [void]$script:TrayMenu.Items.Add($item)
}
$script:Tray.ContextMenuStrip = $script:TrayMenu
$script:Tray.Add_DoubleClick({ Show-MainWindow })
$script:Tray.Visible = $true
Apply-Theme

$script:EditPanels = @($groupPanel,$profilePanel,$configuration,$script:TrayCheck,$viewPanel)
$script:QueueTimer = New-Object Windows.Forms.Timer
$script:QueueTimer.Interval = 250
$script:QueueTimer.Add_Tick({
    try { if ($script:StopQueue) { Update-StopQueue } else { Update-Queue } }
    catch {
        if ($script:StopQueue) { $script:StopQueue.errors+=@($_.Exception.Message); Finish-StopQueue $true; return }
        if ($script:Queue) { $script:Queue.errors += $_.Exception.Message; Finish-Queue $true }
        else { Show-Error $_.Exception.Message }
    }
})
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 2500
$timer.Add_Tick({ if ($script:QueueTickActive) { return }; try { Update-Status; Update-Watchdog } catch { $script:Message.Text = 'Refresh failed: ' + $_.Exception.Message } })
$script:MailboxTimer = New-Object Windows.Forms.Timer
$script:MailboxTimer.Interval=500
$script:MailboxTimer.Add_Tick({
    try { Receive-AutomationCommand } catch { Report-AutomationError $_.Exception.Message }
})
$script:Form.Add_Shown({
    if ($StartHidden) {
        $script:Form.Hide()
        $script:Form.Opacity=1
        $script:Form.ShowInTaskbar=$true
    }
    Refresh-Filters '' '' $false
    $timer.Start()
    $script:MailboxTimer.Start()
    if ($script:Migrated) { $script:Message.Text = "Migrated v$($script:MigratedFrom) configuration. Original saved as programs.json.v$($script:MigratedFrom).bak." }
    elseif ($script:UiReadWarning) { $script:Message.Text = $script:UiReadWarning }
    if ($script:CommandSpec.action -eq 'run') {
        try { Invoke-AutomationCommand $script:CommandSpec $script:InitialSelection }
        catch { Report-AutomationError $_.Exception.Message }
    }
})
$script:Form.Add_Resize({
    if ($script:Form.WindowState -ne 'Minimized') { $script:LastWindowMaximized = ($script:Form.WindowState -eq 'Maximized') }
    if ($script:TrayMode -and $script:Form.WindowState -eq 'Minimized') { Hide-MainWindow }
})
$script:Form.Add_FormClosing({
    param($sender,$e)
    if (-not $script:ExitRequested -and $script:TrayMode -and $e.CloseReason -eq 'UserClosing') {
        $e.Cancel = $true
        Hide-MainWindow
        return
    }
    if ($script:QueueTickActive -and $e.CloseReason -eq 'UserClosing') {
        $e.Cancel = $true; $script:ExitRequested = $false
        $script:Message.Text = 'Wait for the current launch request (including any UAC prompt) to finish before exiting.'
        return
    }
    if ($script:Busy -and $e.CloseReason -eq 'UserClosing') {
        if ([Windows.Forms.MessageBox]::Show('Exit and cancel the remaining launch queue? Already started apps will stay running.','Confirm exit','YesNo','Question') -ne 'Yes') {
            $e.Cancel = $true; $script:ExitRequested = $false
            return
        }
    }
    Capture-WindowPreferences
    Save-UiPreferences
    $timer.Stop(); $script:QueueTimer.Stop(); $script:MailboxTimer.Stop(); $script:Tray.Visible = $false
})
# Application.Run preserves the message loop when the main form is hidden.
try { [Windows.Forms.Application]::Run($script:Form) }
finally {
    $timer.Dispose(); $script:QueueTimer.Dispose(); $script:MailboxTimer.Dispose()
    $script:Tray.Visible = $false; $script:Tray.Dispose(); $script:TrayMenu.Dispose(); $script:RowMenu.Dispose(); $script:Form.Dispose(); $script:ImageList.Dispose()
    foreach ($ico in $script:IconResources) { $ico.Dispose() }
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
}
