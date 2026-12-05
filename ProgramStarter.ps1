#requires -Version 5.1
<#
Program Starter v2.1 - Windows PowerShell 5.1 / Windows 11
Run with Windows PowerShell in STA mode. No administrator rights required.
#>
[CmdletBinding()]
param()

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
$script:Busy = $false
$script:QueueTickActive = $false

function Show-Error([string]$message) {
    [void][System.Windows.Forms.MessageBox]::Show($message, 'Program Starter', 'OK', 'Error')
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
. (Join-Path $PSScriptRoot 'ProgramStarter.Core.ps1')
. (Join-Path $PSScriptRoot 'ProgramStarter.UI.ps1')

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
function Write-LaunchLog([string]$eventName,$program) {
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
        $script:Pending[$key] = [datetime]::Now.AddSeconds(60)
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
    if ($script:Ui.groupByStatus) {
        $item.Group = $script:StatusGroups[$row.status]
    }
    $item.ToolTipText = "$($row.name)`nStatus: $($row.status)`nMonitored path: $($row.path)`nStarter: $($row.starter)"
}
function Sync-List([switch]$Force) {
    if ($script:RebuildingList -or -not $script:List) { return }
    $rows = @(Get-VisibleRows)
    $currentIds = @($script:List.Items | ForEach-Object { $_.Tag.id })
    $desiredIds = @($rows | ForEach-Object { $_.id })
    $recreate = $Force -or (($currentIds -join '|') -cne ($desiredIds -join '|'))
    $selectedId = if ($script:List.SelectedItems.Count) { $script:List.SelectedItems[0].Tag.id } else { '' }
    $topId = ''
    try { if ($script:List.TopItem) { $topId = $script:List.TopItem.Tag.id } } catch {}
    $script:RebuildingList = $true
    $script:List.BeginUpdate()
    try {
        if ($recreate) {
            $script:List.Items.Clear()
            foreach ($row in $rows) {
                $item = New-Object Windows.Forms.ListViewItem($row.name)
                for ($i=1; $i -lt $script:List.Columns.Count; $i++) { [void]$item.SubItems.Add('') }
                $item.ImageKey = Get-AppIconKey $row.program
                Set-ItemValues $item $row
                [void]$script:List.Items.Add($item)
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
    $script:List.ShowGroups = $false
    Apply-Theme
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
        $config = New-Config $programs $groups $profiles $tray
        Save-Config $config
    } catch { Show-Error ("Could not save configuration: " + $_.Exception.Message); return $false }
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
    $memberships = Remove-DanglingMemberships $newPrograms $script:Groups $script:Profiles
    [void](Commit-Config $newPrograms $memberships.groups $memberships.profiles $script:TrayMode)
}
function Get-SelectedProgram {
    if ($script:List.SelectedItems.Count -eq 1) { return $script:List.SelectedItems[0].Tag }
    Show-Error 'Highlight a program row first.'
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
}
function Finish-Queue([bool]$cancelled) {
    if (-not $script:Queue) { return }
    $q = $script:Queue
    $script:Queue = $null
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
function Invoke-QueueStep {
    $q = $script:Queue
    if (-not $q) { return }
    if ($q.index -ge $q.steps.Count) { Finish-Queue $false; return }
    $step = $q.steps[$q.index]
    $p = $step.program
    try {
        if ($null -ne $q.due -and [datetime]::Now -lt $q.due) {
            $remaining = [math]::Ceiling(($q.due - [datetime]::Now).TotalSeconds)
            $script:Message.Text = "$($q.label): $($q.index + 1)/$($q.steps.Count) - $($p.name) in $remaining sec"
            return
        }
        $pathNames = @()
        if ($p.processPath) { $pathNames = @($p.process) }
        $status = Get-ProgramStatus $p @(Get-ProcessSnapshot -Names @($p.process) -PathNames $pathNames)
        if ($status -ne 'Not running') {
            $q.skipped++
            if ($status -in @('Path unknown','Invalid path')) { $q.errors += "$($p.name): skipped because its process path could not be verified." }
        } else {
            if ($null -eq $q.due) { $q.due = [datetime]::Now.AddSeconds($step.delaySeconds) }
            if ([datetime]::Now -lt $q.due) {
                $remaining = [math]::Ceiling(($q.due - [datetime]::Now).TotalSeconds)
                $script:Message.Text = "$($q.label): $($q.index + 1)/$($q.steps.Count) - $($p.name) in $remaining sec"
                return
            }
            Start-Program $p
            $q.started++
            $script:CheckedIds.Remove($p.id)
            foreach ($row in $script:List.Items) { if ($row.Tag.id -eq $p.id) { $row.Checked = $false } }
        }
    } catch { $q.errors += "$($p.name): $($_.Exception.Message)" }
    $q.index++; $q.due = $null
    $script:Message.Text = "$($q.label): $($q.index)/$($q.steps.Count) processed."
    if ($q.cancelRequested) { Finish-Queue $true }
    elseif ($q.index -ge $q.steps.Count) { Finish-Queue $false }
}
function Begin-Queue($steps,[string]$label) {
    if ($script:Busy) { return }
    $steps = @($steps | Where-Object { $null -ne $_ })
    if (-not $steps.Count) { $script:Message.Text = 'No applications selected.'; return }
    $script:Queue = @{ steps = $steps; label = $label; index = 0; due = $null; cancelRequested = $false; started = 0; skipped = 0; errors = @() }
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

$script:Migrated = $false
$script:LastQueueErrors = $null
$script:DialogOpen = $false
# A second instance could otherwise edit the same configuration or start duplicate apps.
$script:Mutex = [System.Threading.Mutex]::new($false,'Local\ProgramStarter-v2')
$ownsMutex = $false
try { $ownsMutex = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }
if (-not $ownsMutex) {
    $script:Mutex.Dispose()
    [void][Windows.Forms.MessageBox]::Show('Program Starter is already running. If its window is hidden, open it from the system tray.','Program Starter','OK','Information')
    exit 0
}
try {
    $config = Load-Config
    $script:Programs = @($config.programs)
    $script:Groups = @($config.groups)
    $script:Profiles = @($config.profiles)
    $script:TrayMode = $config.settings.trayMode
} catch {
    Show-Error ("Cannot read or migrate the saved configuration. Check the configuration and backup files.`n`n$script:ConfigPath`n`n" + $_.Exception.Message)
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
    exit 1
}

$script:Ui = Read-UiPreferences
$script:ColumnDefinitions = @(Get-ColumnDefinitions)
$script:Form = New-Object Windows.Forms.Form
$script:Form.Text = 'Program Starter 2.1'
$script:Form.Size = New-Object Drawing.Size(1240,780)
$script:Form.MinimumSize = New-Object Drawing.Size(790,620)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.Font = New-Object Drawing.Font('Segoe UI',10)
$script:Form.AutoScaleMode = 'Dpi'
$script:Form.Icon = [Drawing.SystemIcons]::Application
Restore-WindowPreferences

$main = New-Object Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'; $main.Padding = New-Object Windows.Forms.Padding(12)
$main.ColumnCount = 1; $main.RowCount = 11
foreach ($style in @('AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','AutoSize','Percent','AutoSize','AutoSize','AutoSize')) {
    if ($style -eq 'Percent') { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
    else { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
}
$script:Form.Controls.Add($main)
$title = New-Label 'Program Starter 2.1'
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
$script:CancelButton = New-Button 'Cancel launch queue' { Request-CancelQueue }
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
foreach ($status in @('Running','Starting','Not running','Path unknown','Invalid path')) {
    $group = New-Object Windows.Forms.ListViewGroup($status)
    [void]$script:List.Groups.Add($group)
    $script:StatusGroups[$status] = $group
}
$script:List.ShowGroups = $script:Ui.groupByStatus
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
    Apply-Theme
    Sync-List
    Save-UiPreferences
})
$script:GroupStatusCheck.Add_CheckedChanged({
    $script:Ui.groupByStatus=$script:GroupStatusCheck.Checked
    $script:List.ShowGroups=$script:Ui.groupByStatus
    Sync-List -Force
    Save-UiPreferences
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
            if ([Windows.Forms.MessageBox]::Show("Remove '$($old.name)' from the list and all memberships? This will not stop or uninstall it.",'Remove program','YesNo','Question') -eq 'Yes') {
                Commit-Programs @($script:Programs | Where-Object { $_.id -ne $old.id })
            }
        } finally { $script:DialogOpen = $false }
    }
}
$configuration.Controls.Add($script:RemoveProgramButton)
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
$tickRow = New-Object Windows.Forms.ToolStripMenuItem('Toggle checkbox')
$tickRow.Add_Click({ if ($script:List.SelectedItems.Count -eq 1) { $r=$script:List.SelectedItems[0]; $r.Checked = -not $r.Checked } })
$editRow = New-Object Windows.Forms.ToolStripMenuItem('Edit application...')
$editRow.Add_Click({ if (-not $script:Busy) { $script:EditProgramButton.PerformClick() } })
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
foreach ($item in @($runRow,$tickRow,(New-Object Windows.Forms.ToolStripSeparator),$editRow,$membershipRow,$removeRow,(New-Object Windows.Forms.ToolStripSeparator),$copyStarter,$copyMonitor)) {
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
    foreach ($item in @($editRow,$membershipRow,$removeRow)) { $item.Enabled=-not $script:Busy }
    $copyMonitor.Enabled=[bool]$row.Tag.processPath
})

$trayPanel = New-Flow
$script:TrayCheck = New-Object Windows.Forms.CheckBox
$script:TrayCheck.Text = 'Minimize and close to system tray'
$script:TrayCheck.AutoSize = $true; $script:TrayCheck.Padding = New-Object Windows.Forms.Padding(4,7,4,4)
$trayPanel.Controls.Add($script:TrayCheck)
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
$script:TrayCancel = New-Object Windows.Forms.ToolStripMenuItem('Cancel launch queue')
$script:TrayCancel.Enabled = $false
$script:TrayCancel.Add_Click({ Request-CancelQueue })
$exitItem = New-Object Windows.Forms.ToolStripMenuItem('Exit')
$exitItem.Add_Click({ if (-not $script:DialogOpen) { $script:ExitRequested = $true; $script:Form.Close() } })
foreach ($item in @($openItem,$script:TrayRunAll,$script:TrayProfiles,$script:TrayCancel,$exitItem)) {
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
    try { Update-Queue }
    catch {
        if ($script:Queue) { $script:Queue.errors += $_.Exception.Message; Finish-Queue $true }
        else { Show-Error $_.Exception.Message }
    }
})
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 2500
$timer.Add_Tick({ if ($script:QueueTickActive) { return }; try { Update-Status } catch { $script:Message.Text = 'Refresh failed: ' + $_.Exception.Message } })
$script:Form.Add_Shown({
    Refresh-Filters '' '' $false
    $timer.Start()
    if ($script:Migrated) { $script:Message.Text = 'Migrated v1 configuration. Original saved as programs.json.v1.bak.' }
    elseif ($script:UiReadWarning) { $script:Message.Text = $script:UiReadWarning }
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
    $timer.Stop(); $script:QueueTimer.Stop(); $script:Tray.Visible = $false
})
# Application.Run preserves the message loop when the main form is hidden.
try { [Windows.Forms.Application]::Run($script:Form) }
finally {
    $timer.Dispose(); $script:QueueTimer.Dispose()
    $script:Tray.Visible = $false; $script:Tray.Dispose(); $script:TrayMenu.Dispose(); $script:RowMenu.Dispose(); $script:Form.Dispose(); $script:ImageList.Dispose()
    foreach ($ico in $script:IconResources) { $ico.Dispose() }
    $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose()
}
