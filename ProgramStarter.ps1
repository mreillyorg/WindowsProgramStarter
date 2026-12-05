#requires -Version 5.1
<#
Program Starter v1.0 - Windows PowerShell 5.1 / Windows 11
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
$script:Programs = @()
$script:Pending = @{}
$script:SessionId = (Get-Process -Id $PID).SessionId
$script:Busy = $false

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
function Get-RunningNames {
    $names = @{}
    foreach ($p in @(Get-SessionProcesses)) { $names[$p.ProcessName] = $true }
    return $names
}
function Load-Config {
    if (-not (Test-Path -LiteralPath $script:ConfigPath -PathType Leaf)) { return }
    $raw = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($null -eq $raw -or $raw.version -ne 1 -or -not $raw.PSObject.Properties['programs']) {
        throw 'Unsupported or invalid configuration file.'
    }
    $ids = @{}
    foreach ($p in @($raw.programs)) {
        if (-not $p.id -or -not $p.name -or -not $p.process -or -not $p.starter -or $ids.ContainsKey([string]$p.id)) {
            throw 'Invalid or duplicate application entry in configuration file.'
        }
        $ids[[string]$p.id] = $true
        $script:Programs += [pscustomobject]@{
            id = [string]$p.id; name = [string]$p.name
            process = (Normalize-ProcessName ([string]$p.process))
            starter = [string]$p.starter; arguments = [string]$p.arguments
            workingDirectory = [string]$p.workingDirectory
        }
    }
}
function Save-Config($programs) {
    [void][IO.Directory]::CreateDirectory($script:ConfigDir)
    $temp = Join-Path $script:ConfigDir ([guid]::NewGuid().ToString() + '.tmp')
    try {
        $json = @{ version = 1; programs = @($programs | Where-Object { $null -ne $_ }) } | ConvertTo-Json -Depth 6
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
        $rows = foreach ($group in @(Get-SessionProcesses | Group-Object ProcessName | Sort-Object Name)) {
            $path = ''
            foreach ($p in $group.Group) {
                try { if ($p.Path) { $path = [string]$p.Path; break } } catch {}
            }
            [pscustomobject]@{ name = $group.Name; count = $group.Count; path = $path }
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
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.selected }
    } finally { $dialog.Dispose() }
}
function Show-ProgramEditor($existing, $discovered) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = if ($existing) { 'Edit program' } else { 'Add program' }
    $dialog.Size = New-Object Drawing.Size(750,375)
    $dialog.MinimumSize = New-Object Drawing.Size(580,375)
    $dialog.StartPosition = 'CenterParent'; $dialog.Font = $script:Form.Font
    $layout = New-Object Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(12)
    $layout.ColumnCount = 3; $layout.RowCount = 8
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
    [void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
    foreach ($i in 0..5) { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100)))
    [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
    $dialog.Controls.Add($layout)
    $fields = @{}
    $labels = @('Display name','Process filename','Starter file','Arguments (optional)','Start in folder (optional)')
    $keys = @('name','process','starter','arguments','workingDirectory')
    for ($i=0; $i -lt $keys.Count; $i++) {
        $box = New-Object Windows.Forms.TextBox
        $box.Dock = 'Fill'
        $layout.Controls.Add((New-Label $labels[$i]),0,$i)
        $layout.Controls.Add($box,1,$i)
        $fields[$keys[$i]] = $box
        if ($i -ne 2 -and $i -ne 4) { $layout.SetColumnSpan($box,2) }
        if ($existing) { $box.Text = [string]$existing.($keys[$i]) }
    }
    if ($existing) { $fields.process.Text = $existing.process + '.exe' }
    if ($discovered) {
        $fields.name.Text = $discovered.name
        $fields.process.Text = $discovered.name + '.exe'
        $fields.starter.Text = $discovered.path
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
    $hint = New-Label "Process filename is what must remain running, not necessarily the starter file.`nUse a full path for the starter. Environment variables such as %LOCALAPPDATA% are supported."
    $layout.Controls.Add($hint,0,5); $layout.SetColumnSpan($hint,3)
    $bottom = New-Object Windows.Forms.FlowLayoutPanel
    $bottom.AutoSize = $true; $bottom.Dock = 'Fill'; $bottom.FlowDirection = 'RightToLeft'
    $layout.Controls.Add($bottom,0,7); $layout.SetColumnSpan($bottom,3)
    $state = @{ result = $null }
    $save = New-Button 'Save' {
        try {
            $name = $fields.name.Text.Trim()
            $process = Normalize-ProcessName $fields.process.Text
            $starter = $fields.starter.Text.Trim().Trim('"')
            $working = $fields.workingDirectory.Text.Trim().Trim('"')
            if (-not $name -or -not $process -or -not $starter) { throw 'Enter a display name, process filename and starter file.' }
            if ($process -match '[\\/:*?"<>|]') { throw 'Enter a process filename only, such as discord.exe.' }
            if (-not [IO.Path]::IsPathRooted((Expand-PathValue $starter))) { throw 'Use a full path for the starter file.' }
            if (-not (Test-Path -LiteralPath (Expand-PathValue $starter) -PathType Leaf)) { throw 'The starter file does not exist. Choose a valid file.' }
            if ($working -and -not [IO.Path]::IsPathRooted((Expand-PathValue $working))) { throw 'Use a full path for the starting folder.' }
            if ($working -and -not (Test-Path -LiteralPath (Expand-PathValue $working) -PathType Container)) { throw 'The starting folder does not exist.' }
            $id = if ($existing) { $existing.id } else { [guid]::NewGuid().ToString() }
            $state.result = [pscustomobject]@{
                id = $id; name = $name; process = $process; starter = $starter
                arguments = $fields.arguments.Text; workingDirectory = $working
            }
            $dialog.DialogResult = 'OK'; $dialog.Close()
        } catch { Show-Error $_.Exception.Message }
    }
    $cancel = New-Button 'Cancel' { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
    $bottom.Controls.Add($cancel); $bottom.Controls.Add($save)
    $dialog.AcceptButton = $save; $dialog.CancelButton = $cancel
    try {
        if ($dialog.ShowDialog($script:Form) -eq 'OK') { return $state.result }
    } finally { $dialog.Dispose() }
}
function Get-ProgramStatus($program, $running) {
    if ($running.ContainsKey($program.process)) {
        $script:Pending.Remove($program.process)
        return 'Running'
    }
    if ($script:Pending.ContainsKey($program.process)) {
        if ([datetime]::Now -lt $script:Pending[$program.process]) { return 'Starting' }
        $script:Pending.Remove($program.process)
    }
    return 'Not running'
}
function Update-Status {
    $running = Get-RunningNames
    $countRunning = 0; $countMissing = 0; $countStarting = 0
    foreach ($item in $script:List.Items) {
        $status = Get-ProgramStatus $item.Tag $running
        $item.SubItems[1].Text = $status
        switch ($status) {
            'Running' { $item.ForeColor = [Drawing.Color]::ForestGreen; $countRunning++ }
            'Starting' { $item.ForeColor = [Drawing.Color]::DarkGoldenrod; $countStarting++ }
            default { $item.ForeColor = [Drawing.Color]::Firebrick; $countMissing++ }
        }
    }
    $script:Summary.Text = "$($script:Programs.Count) configured   |   $countRunning running   |   $countMissing not running   |   $countStarting starting"
}
function Rebuild-List {
    $checks = @{}
    foreach ($item in $script:List.Items) { $checks[$item.Tag.id] = $item.Checked }
    $script:List.BeginUpdate()
    try {
        $script:List.Items.Clear()
        foreach ($p in $script:Programs) {
            $item = New-Object Windows.Forms.ListViewItem($p.name)
            [void]$item.SubItems.Add('Checking...')
            [void]$item.SubItems.Add($p.process + '.exe')
            [void]$item.SubItems.Add($p.starter)
            $item.Tag = $p
            [void]$script:List.Items.Add($item)
            if ($checks.ContainsKey($p.id)) { $item.Checked = $checks[$p.id] }
        }
    } finally { $script:List.EndUpdate() }
    Update-Status
}
function Commit-Programs($newPrograms) {
    try {
        Save-Config $newPrograms
        $script:Programs = @($newPrograms | Where-Object { $null -ne $_ })
        Rebuild-List
        $script:Message.Text = 'Configuration saved.'
    } catch { Show-Error ("Could not save configuration: " + $_.Exception.Message) }
}
function Get-SelectedProgram {
    if ($script:List.SelectedItems.Count -eq 1) { return $script:List.SelectedItems[0].Tag }
    Show-Error 'Highlight a program row first.'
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
    Start-Process @options
    $script:Pending[$program.process] = [datetime]::Now.AddSeconds(20)
}
function Invoke-StartPrograms([bool]$checkedOnly) {
    if ($script:Busy) { return }
    $script:Busy = $true
    $started = 0; $skipped = 0; $errors = @()
    try {
        foreach ($item in $script:List.Items) {
            if ($checkedOnly -and -not $item.Checked) { continue }
            $p = $item.Tag
            try {
                # Recheck immediately before every launch (another launcher may have started it).
                if ((Get-ProgramStatus $p (Get-RunningNames)) -ne 'Not running') { $skipped++; continue }
                Start-Program $p
                $started++
                $item.Checked = $false
            } catch { $errors += "$($p.name): $($_.Exception.Message)" }
        }
        Update-Status
        $script:Message.Text = "Launch requests: $started; already running/starting: $skipped; errors: $($errors.Count)."
        if ($errors.Count) { Show-Error ($errors -join "`n`n") }
    } finally { $script:Busy = $false }
}

try { Load-Config } catch {
    Show-Error ("Cannot read the saved configuration. No changes have been made.`n`n$script:ConfigPath`n`n" + $_.Exception.Message)
    exit 1
}

$script:Form = New-Object Windows.Forms.Form
$script:Form.Text = 'Program Starter'
$script:Form.Size = New-Object Drawing.Size(1020,600)
$script:Form.MinimumSize = New-Object Drawing.Size(670,440)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.Font = New-Object Drawing.Font('Segoe UI',10)
$script:Form.AutoScaleMode = 'Dpi'

$main = New-Object Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'; $main.Padding = New-Object Windows.Forms.Padding(12)
$main.ColumnCount = 1; $main.RowCount = 6
foreach ($style in @('AutoSize','AutoSize','AutoSize','Percent','AutoSize','AutoSize')) {
    if ($style -eq 'Percent') { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('Percent',100))) }
    else { [void]$main.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize'))) }
}
$script:Form.Controls.Add($main)
$title = New-Label 'Program Starter'
$title.Font = New-Object Drawing.Font('Segoe UI',18,[Drawing.FontStyle]::Bold)
$main.Controls.Add($title,0,0)
$main.Controls.Add((New-Label 'Tick the programs you want to start, or launch every missing program. Running programs are always skipped.'),0,1)

$actions = New-Object Windows.Forms.FlowLayoutPanel
$actions.AutoSize = $true; $actions.Dock = 'Fill'; $actions.WrapContents = $true
$actions.Controls.Add((New-Button 'Run checked' { Invoke-StartPrograms $true }))
$actions.Controls.Add((New-Button 'Run all not running' { Invoke-StartPrograms $false }))
$actions.Controls.Add((New-Button 'Tick missing' {
    Update-Status
    foreach ($item in $script:List.Items) { $item.Checked = ($item.SubItems[1].Text -eq 'Not running') }
}))
$actions.Controls.Add((New-Button 'Untick all' { foreach ($item in $script:List.Items) { $item.Checked = $false } }))
$actions.Controls.Add((New-Button 'Refresh' { Update-Status }))
$main.Controls.Add($actions,0,2)

$script:List = New-ListView
$script:List.CheckBoxes = $true
[void]$script:List.Columns.Add('Program',220)
[void]$script:List.Columns.Add('Status',120)
[void]$script:List.Columns.Add('Process filename',185)
[void]$script:List.Columns.Add('Starter file',440)
$main.Controls.Add($script:List,0,3)

$configuration = New-Object Windows.Forms.FlowLayoutPanel
$configuration.AutoSize = $true; $configuration.Dock = 'Fill'; $configuration.WrapContents = $true
$configuration.Controls.Add((New-Button 'Add manually...' {
    $new = Show-ProgramEditor $null $null
    if ($new) { Commit-Programs @($script:Programs + $new) }
}))
$configuration.Controls.Add((New-Button 'Discover processes...' {
    $found = Show-ProcessPicker
    if ($found) {
        $new = Show-ProgramEditor $null $found
        if ($new) { Commit-Programs @($script:Programs + $new) }
    }
}))
$edit = {
    $old = Get-SelectedProgram
    if ($old) {
        $new = Show-ProgramEditor $old $null
        if ($new) { Commit-Programs @($script:Programs | ForEach-Object { if ($_.id -eq $old.id) { $new } else { $_ } }) }
    }
}
$configuration.Controls.Add((New-Button 'Edit selected...' $edit))
$script:List.Add_DoubleClick($edit)
$configuration.Controls.Add((New-Button 'Remove selected' {
    $old = Get-SelectedProgram
    if ($old -and [Windows.Forms.MessageBox]::Show("Remove '$($old.name)' from your configured list? This will not stop or uninstall it.",'Remove program','YesNo','Question') -eq 'Yes') {
        Commit-Programs @($script:Programs | Where-Object { $_.id -ne $old.id })
    }
}))
$configuration.Controls.Add((New-Button 'Open config folder' {
    try { [void][IO.Directory]::CreateDirectory($script:ConfigDir); Start-Process explorer.exe -ArgumentList ('"' + $script:ConfigDir + '"') }
    catch { Show-Error $_.Exception.Message }
}))
$main.Controls.Add($configuration,0,4)
$footer = New-Object Windows.Forms.FlowLayoutPanel
$footer.FlowDirection = 'TopDown'; $footer.AutoSize = $true; $footer.Dock = 'Fill'; $footer.WrapContents = $false
$script:Summary = New-Label ''
$script:Message = New-Label 'Add programs manually or discover processes to get started.'
$footer.Controls.Add($script:Summary); $footer.Controls.Add($script:Message)
$main.Controls.Add($footer,0,5)

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 2500
$timer.Add_Tick({ if (-not $script:Busy) { try { Update-Status } catch { $script:Message.Text = 'Refresh failed: ' + $_.Exception.Message } } })
$script:Form.Add_Shown({ Rebuild-List; $timer.Start() })
$script:Form.Add_FormClosed({ $timer.Stop() })
try { [void]$script:Form.ShowDialog() } finally { $timer.Dispose(); $script:Form.Dispose() }
