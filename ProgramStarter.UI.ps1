# User interface preferences and presentation helpers. No launch actions here.
function Get-ColumnDefinitions {
    @(
        [pscustomobject]@{key='name'; title='Program'; width=205; visible=$true},
        [pscustomobject]@{key='status'; title='Status'; width=110; visible=$true},
        [pscustomobject]@{key='uptime'; title='Uptime'; width=105; visible=$false},
        [pscustomobject]@{key='process'; title='Process filename'; width=155; visible=$true},
        [pscustomobject]@{key='groups'; title='Groups'; width=140; visible=$true},
        [pscustomobject]@{key='profiles'; title='Profiles'; width=150; visible=$true},
        [pscustomobject]@{key='path'; title='Monitored EXE path'; width=240; visible=$true},
        [pscustomobject]@{key='starter'; title='Starter file'; width=300; visible=$true},
        [pscustomobject]@{key='memory'; title='Memory (working set)'; width=145; visible=$false}
    )
}
function New-UiPreferences {
    $columns = @{}
    foreach ($d in @(Get-ColumnDefinitions)) {
        $columns[$d.key] = @{ width = $d.width; visible = $d.visible }
    }
    return @{
        version = 1; theme = 'System'; columns = $columns; sortKey = 'name'
        descending = $false; groupByStatus = $false; window = $null
    }
}
function ConvertTo-UiPreferences($raw) {
    $prefs = New-UiPreferences
    if ($null -eq $raw -or $raw.version -ne 1) { return $prefs }
    if ($raw.theme -in @('System','Light','Dark')) { $prefs.theme = [string]$raw.theme }
    if ($raw.sortKey -in $prefs.columns.Keys) { $prefs.sortKey = [string]$raw.sortKey }
    if ($raw.descending -is [bool]) { $prefs.descending = $raw.descending }
    if ($raw.groupByStatus -is [bool]) { $prefs.groupByStatus = $raw.groupByStatus }
    foreach ($d in @(Get-ColumnDefinitions)) {
        $saved = $null
        if ($raw.columns -is [System.Collections.IDictionary]) { $saved = $raw.columns[$d.key] }
        elseif ($null -ne $raw.columns) { $saved = $raw.columns.($d.key) }
        if ($null -eq $saved) { continue }
        $w = 0
        if ([int]::TryParse([string]$saved.width,[ref]$w) -and $w -ge 45 -and $w -le 3000) {
            $prefs.columns[$d.key].width = $w
        }
        if ($saved.visible -is [bool]) { $prefs.columns[$d.key].visible = $saved.visible }
    }
    # Program and Status must remain visible for safe, intelligible launching.
    $prefs.columns['name'].visible = $true
    $prefs.columns['status'].visible = $true
    if (-not $prefs.columns[$prefs.sortKey].visible) { $prefs.sortKey = 'name'; $prefs.descending = $false }
    if ($raw.window) {
        $x=0; $y=0; $w=0; $h=0
        if ([int]::TryParse([string]$raw.window.x,[ref]$x) -and
            [int]::TryParse([string]$raw.window.y,[ref]$y) -and
            [int]::TryParse([string]$raw.window.width,[ref]$w) -and
            [int]::TryParse([string]$raw.window.height,[ref]$h) -and
            $w -ge 400 -and $w -le 15000 -and $h -ge 300 -and $h -le 15000) {
            $prefs.window = @{ x=$x; y=$y; width=$w; height=$h; maximized=($raw.window.maximized -eq $true) }
        }
    }
    return $prefs
}
function Read-UiPreferences {
    try {
        if (Test-Path -LiteralPath $script:UiPath -PathType Leaf) {
            $raw = Get-Content -LiteralPath $script:UiPath -Raw -Encoding UTF8 | ConvertFrom-Json
            return (ConvertTo-UiPreferences $raw)
        }
    } catch { $script:UiReadWarning = 'View preferences could not be read; defaults are in use.' }
    return (New-UiPreferences)
}
function Save-UiPreferences {
    $temp = $null
    try {
        [void][IO.Directory]::CreateDirectory($script:ConfigDir)
        $temp = Join-Path $script:ConfigDir ([guid]::NewGuid().ToString() + '.tmp')
        [IO.File]::WriteAllText($temp,(ConvertTo-Json -InputObject $script:Ui -Depth 8),(New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($script:UiPath)) { [IO.File]::Replace($temp,$script:UiPath,($script:UiPath+'.bak')) }
        else { [IO.File]::Move($temp,$script:UiPath) }
    } catch {
        if ($script:Message) { $script:Message.Text = 'Could not save view preferences: ' + $_.Exception.Message }
    } finally { if ($temp -and [IO.File]::Exists($temp)) { try { [IO.File]::Delete($temp) } catch {} } }
}
function Restore-WindowPreferences {
    $w = $script:Ui.window
    if (-not $w) { return }
    $rect = New-Object Drawing.Rectangle($w.x,$w.y,$w.width,$w.height)
    $screen = [Windows.Forms.Screen]::FromRectangle($rect)
    $work = $screen.WorkingArea
    $width = [Math]::Min($w.width,$work.Width)
    $height = [Math]::Min($w.height,$work.Height)
    $width = [Math]::Max($script:Form.MinimumSize.Width,$width)
    $height = [Math]::Max($script:Form.MinimumSize.Height,$height)
    $intersection = [Drawing.Rectangle]::Intersect($rect,$work)
    if ($intersection.Width -ge 100 -and $intersection.Height -ge 100) {
        $x = [Math]::Max($work.Left,[Math]::Min($w.x,$work.Right-$width))
        $y = [Math]::Max($work.Top,[Math]::Min($w.y,$work.Bottom-$height))
    } else {
        # A previously attached monitor is no longer available.
        $x = $work.Left + [int](($work.Width-$width)/2)
        $y = $work.Top + [int](($work.Height-$height)/2)
    }
    $script:Form.StartPosition = 'Manual'
    $script:Form.Bounds = New-Object Drawing.Rectangle($x,$y,$width,$height)
    $script:LastWindowMaximized = [bool]$w.maximized
    if ($w.maximized) { $script:Form.WindowState = 'Maximized' }
}
function Capture-WindowPreferences {
    if (-not $script:Form -or $script:Form.IsDisposed) { return }
    $state = $script:Form.WindowState
    if ($state -eq 'Minimized') {
        $b = $script:Form.RestoreBounds
        $maximized = $script:LastWindowMaximized
    } elseif ($state -eq 'Maximized') {
        $b = $script:Form.RestoreBounds; $maximized = $true
    } else {
        $b = $script:Form.Bounds; $maximized = $false
    }
    if ($b.Width -gt 0 -and $b.Height -gt 0) {
        $script:Ui.window = @{ x=$b.X; y=$b.Y; width=$b.Width; height=$b.Height; maximized=[bool]$maximized }
    }
    if ($state -ne 'Minimized') { $script:LastWindowMaximized = $maximized }
}
function Get-ThemeIsDark {
    if ([Windows.Forms.SystemInformation]::HighContrast) { return $false }
    if ($script:Ui.theme -eq 'Dark') { return $true }
    if ($script:Ui.theme -eq 'Light') { return $false }
    try {
        $v = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme
        return ($v.AppsUseLightTheme -eq 0)
    } catch { return $false }
}
function Set-ControlTheme($control,[bool]$dark) {
    if ($dark) {
        $bg = [Drawing.Color]::FromArgb(31,33,38)
        $fg = [Drawing.Color]::FromArgb(232,234,238)
        $inputBg = [Drawing.Color]::FromArgb(43,46,53)
        $buttonBg = [Drawing.Color]::FromArgb(56,60,69)
    } else {
        $bg = [Drawing.SystemColors]::Control
        $fg = [Drawing.SystemColors]::ControlText
        $inputBg = [Drawing.SystemColors]::Window
        $buttonBg = [Drawing.SystemColors]::Control
    }
    if ($control -is [Windows.Forms.Button]) {
        $control.UseVisualStyleBackColor = -not $dark
        $control.FlatStyle = if ($dark) { 'Flat' } else { 'Standard' }
        $control.BackColor = $buttonBg; $control.ForeColor = $fg
        if ($dark) { $control.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(94,99,112) }
    } elseif ($control -is [Windows.Forms.ListView] -or $control -is [Windows.Forms.TextBox] -or
              $control -is [Windows.Forms.ComboBox] -or $control -is [Windows.Forms.NumericUpDown] -or
              $control -is [Windows.Forms.CheckedListBox]) {
        $control.BackColor = $inputBg; $control.ForeColor = $fg
        if ($control -is [Windows.Forms.ListView] -and $control.GridLines -ne (-not $dark)) { $control.GridLines = -not $dark }
    } else {
        $control.BackColor = $bg; $control.ForeColor = $fg
    }
    foreach ($child in @($control.Controls)) { try { Set-ControlTheme $child $dark } catch {} }
}
function Set-MenuTheme($menu,[bool]$dark) {
    if (-not $menu) { return }
    $menu.BackColor = [Drawing.SystemColors]::Menu
    $menu.ForeColor = [Drawing.SystemColors]::MenuText
    foreach ($item in @($menu.Items)) {
        $item.BackColor = [Drawing.SystemColors]::Menu
        $item.ForeColor = [Drawing.SystemColors]::MenuText
        if ($item -is [Windows.Forms.ToolStripDropDownItem] -and $item.HasDropDownItems) {
            Set-MenuTheme $item.DropDown $dark
        }
    }
}
function Apply-Theme {
    $script:Dark = Get-ThemeIsDark
    try { Set-ControlTheme $script:Form $script:Dark } catch {}
    try { Set-MenuTheme $script:TrayMenu $script:Dark } catch {}
    try { Set-MenuTheme $script:RowMenu $script:Dark } catch {}
}
function Get-StatusColor([string]$status) {
    if ([Windows.Forms.SystemInformation]::HighContrast) { return [Drawing.SystemColors]::WindowText }
    if ($script:Dark) {
        switch ($status) {
            'Running' { return [Drawing.Color]::FromArgb(124,222,157) }
            'Not running' { return [Drawing.Color]::FromArgb(255,151,151) }
            'Starting' { return [Drawing.Color]::FromArgb(252,206,111) }
            default { return [Drawing.Color]::FromArgb(252,206,111) }
        }
    }
    switch ($status) {
        'Running' { return [Drawing.Color]::ForestGreen }
        'Not running' { return [Drawing.Color]::Firebrick }
        default { return [Drawing.Color]::DarkGoldenrod }
    }
}
function Get-AppIconKey($program) {
    foreach ($candidate in @($program.processPath,$program.starter)) {
        if (-not $candidate) { continue }
        $key = ''
        try {
            $path = Expand-PathValue $candidate
            # Avoid contacting network shares only to get a decorative icon.
            if ($path -notmatch '^[A-Za-z]:[\\/]') { continue }
            $key = 'file:' + $path
            if ($script:ImageList.Images.ContainsKey($key)) { return $key }
            if ($script:FailedIconPaths.ContainsKey($key)) { continue }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $script:FailedIconPaths[$key]=$true; continue }
            $ico = [Drawing.Icon]::ExtractAssociatedIcon($path)
            if ($ico) {
                try {
                    $script:ImageList.Images.Add($key,$ico)
                    $script:IconResources += $ico
                } catch { $ico.Dispose(); throw }
                return $key
            }
            $script:FailedIconPaths[$key]=$true
        } catch { if ($key) { $script:FailedIconPaths[$key]=$true } }
    }
    return 'default'
}
function Get-MembershipText($program) {
    return [pscustomobject]@{
        groups = (@($script:Groups | Where-Object { $program.id -in $_.members } | ForEach-Object { $_.name }) -join ', ')
        profiles = (@($script:Profiles | Where-Object { $program.id -in @($_.steps | ForEach-Object { $_.programId }) } | ForEach-Object { $_.name }) -join ', ')
    }
}
function Test-ViewMatch($row,[string]$search,[string]$statusFilter) {
    if ($statusFilter -eq 'Uncertain') {
        if ($row.status -notin @('Path unknown','Invalid path')) { return $false }
    } elseif ($statusFilter -and $statusFilter -ne 'All statuses' -and $row.status -ne $statusFilter) { return $false }
    if ($search.Trim()) {
        $text = @($row.name,$row.process,$row.path,$row.starter,$row.groups,$row.profiles) -join ' '
        foreach ($term in @($search.Trim() -split '\s+')) {
            if ($text.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
        }
    }
    return $true
}
function Get-OrderedRows($rows,[string]$sortKey,[bool]$descending) {
    # Numeric values sort numerically, textual columns case-insensitively.
    $numeric = $sortKey -in @('uptime','memory')
    $selector = {
        $v = $_.($sortKey)
        if ($numeric) { if ($null -eq $v) { -1 } else { [double]$v } }
        else { [string]$v }
    }
    return @($rows | Sort-Object -Property @{Expression=$selector;Descending=$descending}, @{Expression={$_.name};Descending=$false}, @{Expression={$_.id};Descending=$false})
}
function Format-Uptime($seconds) {
    if ($null -eq $seconds) { return '-' }
    $span = [TimeSpan]::FromSeconds([Math]::Max(0,[double]$seconds))
    if ($span.TotalDays -ge 1) { return ('{0}d {1}h {2}m' -f [Math]::Floor($span.TotalDays),$span.Hours,$span.Minutes) }
    if ($span.TotalHours -ge 1) { return ('{0}h {1}m' -f [Math]::Floor($span.TotalHours),$span.Minutes) }
    if ($span.TotalMinutes -ge 1) { return ('{0}m {1}s' -f [Math]::Floor($span.TotalMinutes),$span.Seconds) }
    return ('{0}s' -f $span.Seconds)
}
function Format-Memory($bytes) {
    if ($null -eq $bytes) { return '-' }
    return ('{0:N1} MB' -f ($bytes / 1MB))
}
function Get-ProgramMetrics($program,$snapshot) {
    $matches = @($snapshot | Where-Object { $_.name -ieq $program.process })
    if ($program.processPath) {
        $target = ConvertTo-MatchPath $program.processPath
        $matches = @($matches | Where-Object { $_.path -and $_.path -ieq $target })
    }
    $starts = @($matches | Where-Object { $null -ne $_.start } | ForEach-Object { $_.start } | Sort-Object)
    $memory = @($matches | Where-Object { $null -ne $_.memory } | ForEach-Object { $_.memory })
    return [pscustomobject]@{
        uptime = if ($starts.Count) { [Math]::Max(0,([datetime]::Now-$starts[0]).TotalSeconds) } else { $null }
        memory = if ($memory.Count) { ($memory | Measure-Object -Sum).Sum } else { $null }
    }
}
