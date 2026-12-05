# Program Starter 2.4.1

**Requirements:** Windows 11 / Windows PowerShell 5.1 (included with Windows).

## v2.4.1 maintenance update

Fixes a WinForms list-item ownership exception when changing **Appearance** with status grouping enabled. Theme changes and group/status transitions now rebuild detached rows and fresh groups while retaining checkmarks and selection. Ordinary status refreshes update text without reassigning a hosted row to a group. Appearance/group errors are also recorded in the existing launch log.

Upgrade from v2.4 by exiting the running instance and replacing all distribution files. No schema change or configuration reset is required.

## Upgrade from 1.0

1. Close the original Program Starter window completely.
2. Extract the ZIP into a folder (e.g. `C:\Tools\ProgramStarter-v2`).

   Alternatively, replace the old launcher and script with **all files** in the ZIP. The `ProgramStarter.Core.ps1`, `ProgramStarter.UI.ps1`, `ProgramStarter.Automation.ps1`, `ProgramStarter.Launch.ps1` and new `ProgramStarter.Lifecycle.ps1` files are required.
3. Double-click `ProgramStarter.cmd`.
4. Your original applications, filenames, launch commands, arguments, and working directories are retained. Migration happens on first startup. They initially appear under **All programs** and **Ungrouped**; no group or profile memberships are assumed.

## Upgrade from 2.0, 2.0.1, 2.1, 2.2 or 2.3

Close Program Starter completely (including the tray icon) and replace all files. The v1, v2 or v3 configuration migrates automatically to schema 4, preserving the original as the corresponding `programs.json.v1.bak`, `programs.json.v2.bak` or `programs.json.v3.bak`. Programs, groups, profiles, IDs, paths, tray settings, profile order and delays are retained. Existing launch policies are retained; new lifecycle policies default to passive monitoring; view preferences and existing shortcuts remain compatible if you retain the installation directory.

### UAC and slow-starting applications

The launch queue is paused while a launch request is in progress. Pending status is reserved before invoking Windows, and the configurable startup grace period (60 seconds by default) begins when the request returns. Filename-only monitoring no longer reads executable paths. Monitoring does not restart closed apps unless you explicitly opt in to the new watchdog for the current session.

The local `launch.log` in the configuration folder records launch requests, returns, failures, readiness checks, dependency waits and skips without starter paths or arguments. If multiple elevation prompts occur with only one request, examine whether the application or its starter is invoking elevation itself. Do not disable UAC.

## What's new in 2.4: application lifecycle management

### Restart Program Starter itself

Double-click either launcher without arguments. If a resident v2.4 instance is found, the new launcher asks:

- **Yes:** Ask the resident instance to exit gracefully, wait for its single-instance lock to be released, then start this copy with the original arguments. Running managed applications are left alone.
- **No:** Leave the resident instance running and forward the original command (normally open its window).
- **Cancel:** Do nothing.

Restart is refused while a launch/stop queue, modal dialog or unexpired launch grace period is active. The utility never force-kills a PowerShell process and will not start a second instance if the existing one does not exit. It waits up to 30 seconds for the single-instance lock after the exit acknowledgement.

If the running version is v2.2 or v2.3, it does not understand the new graceful exit protocol. Exit it using the tray menu when prompted, then click OK; the new instance waits for its lock. Versions before v2.2 must be exited manually before upgrading.

To preserve unattended automation, launchers with explicit arguments and existing shortcuts keep their previous forwarding behaviour. Add `-RestartIfRunning` to explicitly request the prompt for such an invocation:

```powershell
.\ProgramStarter-Hidden.cmd
.\ProgramStarter-Hidden.cmd -StartHidden -RestartIfRunning
.\ProgramStarter-Hidden.cmd -Profile "Gaming Evening" -RestartIfRunning
```

The last two examples prompt even though arguments are supplied. Direct script invocation also supports the switch. Check-only is read-only and cannot be combined with restart.

### Lifecycle policies

Highlight an application and choose **Lifecycle...**, or right-click it and choose **Lifecycle policy...**.

| Setting | Default |
| --- | --- |
| Eligible for optional watchdog restart | Off |
| Protect from Stop / Restart commands | Off |
| Graceful stop timeout | 30 seconds (5–120 seconds) |

All existing launch policies and settings remain available. Stop/restart and watchdog require a full monitored executable path.

### Graceful stop and restart

- Right-click a running application and choose **Stop selected...** or **Restart selected...**. Confirm the action.
- Stop requests a normal application-window close, then waits asynchronously for the matching process to exit. Applications can still ask you to save unsaved work.
- Restart starts the normal dependency-aware launch queue only after the monitored process is verified absent. If it does not exit, no kill or restart is attempted.
- **Stop profile...** processes the selected profile in reverse startup order. It does not launch or stop anything outside that selection.
- Profile shutdown skips apps that belong to multiple groups or multiple profiles. Single-app shutdown warns about shared membership. Explicit stop protection, overlapping targets, running/uncertain dependent apps and unverified paths block shutdown for both modes.
- Multiple exact matching processes, inaccessible same-name processes, no closable main window, elevated access restrictions and apps that minimize to tray instead of exiting may require closing manually.
- The **Cancel current queue** button cancels remaining steps; it cannot undo a close request already sent.

### Opt-in watchdog

This is deliberately a two-step opt-in:

1. Mark an app as eligible in **Lifecycle...**.
2. Tick **Watchdog (this session)** in the main window or tray menu.

The watchdog is disabled at every new Program Starter session, including after restarting. It does not start apps that were never observed running. It waits for at least 10 seconds of missing status, then submits a normal launch queue request for the app. Uncertain paths and starting status are not treated as missing. Exact path detection is required and overlapping targets are skipped.

There is at most one request per observed running cycle, capped at three per app per hour while watchdog remains enabled. A failed launch is not retried until the process is observed running again; existing dependency and UAC protections still apply. Manual external closures can trigger watchdog just like crashes; pause watchdog before deliberately closing apps. Stop/restart commands and configuration edits automatically pause watchdog. It is also inactive during queues and dialogs.

For UAC-sensitive applications such as ExitLag, leave watchdog disabled unless you deliberately want recovery requests; a new disappearance after a successful run can require another UAC approval.

Lifecycle and watchdog events are recorded in the existing **Launch history...** viewer.

## Introduced in 2.3: intelligent launch management

Highlight an application and select **Launch policy...** (also available by right-clicking an application).

### Per-application policy

| Setting | Default | Behaviour |
| --- | --- | --- |
| Startup grace | 60 seconds | Suppress repeat requests for the same detection target while the application has not yet been detected. Starts after Windows returns from the launch request, not while a UAC prompt is open. |
| Dependency timeout | 60 seconds | Skip this application if its selected prerequisites do not become ready within the wait. |
| Readiness timeout | 60 seconds | Continue the queue with a reported error if this application fails its optional readiness wait. |
| Readiness condition | Process running | Used when another application depends on this one, and when waiting for readiness is enabled. |
| Wait for readiness | Off | Hold the next queue step until this application is ready or its timeout expires. |
| Prerequisites | None | Each selected prerequisite must be ready before a missing application is started. |

All three timeout/grace values can be set independently from 1 to 3600 seconds. Keep a generous grace period for slow or elevated applications.

### Readiness conditions

All conditions require the configured monitored process to be running, including its exact executable path if configured. Additional requirements are:

| Condition | Target |
| --- | --- |
| Process running | No additional condition. |
| Main window available | A matching process has a nonzero main window handle. Not suitable for tray-only applications. |
| Windows service running | Exact service name, as shown in Services properties (not the display name). |
| Local TCP port accepting connections | Port number, 1–65535. A short connection to IPv4 loopback (127.0.0.1); no remote host or protocol/authentication check. |
| Local file/folder exists | A full local drive path; environment variables supported. Use an accessible local disk, not a mapped network drive. Existence alone does not guarantee fresh data. |

Readiness probes are performed only when required by an active launch queue, not by ongoing monitoring or check-only CLI commands. A matching process or port is not proof that an application is responsive. A service/file/port may be shared with another application.

### Example: gaming profile

1. Add ExitLag and your game as applications, if not already present.
2. In ExitLag's launch policy, set startup grace to 120 seconds if desired. Leave readiness on **Process running** unless another tested condition is more appropriate.
3. In the game's launch policy, tick ExitLag under **Prerequisites** and set a dependency timeout of 120 seconds.
4. In a gaming launch profile, place ExitLag before the game and retain your chosen delays. Optionally enable ExitLag's **Wait for readiness** if you want subsequent independent steps to wait too.
5. Run the profile. If ExitLag has not become ready, the game's launch is skipped with an error when its timeout expires.

Dependencies are per application and shared across groups and profiles. Each profile still has independent order and delays. The selected queue never automatically inserts an unselected prerequisite or changes your profile order. If a prerequisite is not part of the queue, it must be started independently. If it appears later in the queue, the dependent step may time out before the prerequisite is reached. Circular, self and nonexistent dependencies are rejected. Removing an application also removes its prerequisite references.

Only missing applications are launched; already running applications are left alone. If **Wait for readiness** is selected, a running or starting application can also hold the queue until ready. Dependencies are checked before the launch delay and again when the delay expires. A failed dependency or readiness timeout does not retry, terminate or restart any process. Cancel the queue to stop pending steps (a Windows launch request already in progress cannot be undone).

### Launch diagnostics

Select **Launch history...** near the tray controls to see the last 250 events across the current and previous rotated log files. Refresh to retrieve the latest entries. Queue history records skipped apps, prerequisite names, readiness modes, timeout events and queue completion/cancellation. It does not log starter paths, command arguments or readiness targets.

## Introduced in 2.2: automation and integration

Open **Automation...** in the main window to create profile shortcuts, manage Windows login startup, and export or import your application configuration.

### Command-line control

The existing launchers accept command-line arguments. The hidden launcher hides the console but does not hide the GUI unless `-StartHidden` is also supplied.

From PowerShell in the Program Starter directory:

```powershell
.\ProgramStarter-Hidden.cmd -Profile "Gaming Evening" -StartHidden
.\ProgramStarter-Hidden.cmd -Group "Development" -RunMissing -StartHidden
.\ProgramStarter-Hidden.cmd -RunMissing -StartHidden
.\ProgramStarter-Hidden.cmd -StartHidden
```

| Parameter | Behaviour |
| --- | --- |
| `-Profile "Name"` | Run the named launch profile, using its saved order and delays. |
| `-ProfileId "ID"` | Run a profile by its stable configuration ID; used by desktop shortcuts. |
| `-Group "Name" -RunMissing` | Run missing applications in the named group. |
| `-RunMissing` | Run all missing configured applications. |
| `-StartHidden` | Start Program Starter in the system tray if it is not already running. |
| `-CheckOnly` | Report a read-only process snapshot, with no application launches or GUI. |
| `-AsJson` | With `-CheckOnly`, produce machine-readable JSON. |

Only one group or profile selector may be supplied. `-CheckOnly` may be combined with a group or profile selector but not with `-RunMissing` or `-StartHidden`.

If an instance is already running, commands are passed to that instance within your Windows user account/session. The existing queue is reused; no second launch engine is created. An already visible instance is not hidden by `-StartHidden`. Running either launcher without arguments now prompts to restart the resident instance. Choose No to open it instead.

A successful command acknowledgement means the request was accepted, not that all applications have completed startup. Commands are rejected when a launch queue or modal dialog is already active (or can time out while a UAC prompt is open). Do not blindly retry a timed-out request: check the existing instance and launch log first. The sender waits up to 20 seconds, and stale requests are not executed.

If no instance exists, a launch command starts Program Starter and keeps it running for monitoring. The console launcher waits until that instance exits; use the hidden launcher for desktop/task automation that should return immediately. The hidden launcher itself cannot return the final launch outcome.

### Read-only status checks

Use the console launcher for status output and exit codes:

```powershell
.\ProgramStarter.cmd -CheckOnly
.\ProgramStarter.cmd -Group "Development" -CheckOnly
.\ProgramStarter.cmd -Profile "Gaming Evening" -CheckOnly -AsJson
$LASTEXITCODE
```

Exit codes for check-only requests:

| Code | Meaning |
| --- | --- |
| 0 | All selected applications are running (including an empty selection). |
| 1 | Invalid arguments, configuration or command error. |
| 2 | At least one selected application is not running or its status is uncertain. |

Status checks do not launch applications, rewrite the configuration or query optional resource metrics. They take an independent process snapshot, so they do not reflect the resident instance's in-memory startup grace periods.

### Desktop shortcuts for profiles

1. Open **Automation...**.
2. Choose a launch profile.
3. Click **Create Desktop shortcut**.

The shortcut starts the profile through the existing instance, or starts Program Starter hidden if no instance is running. Shortcuts use the profile ID, so renaming a profile does not break its shortcut. If you delete a profile, its shortcut will report an error. Recreate shortcuts if you move the Program Starter installation to another directory.

### Start Program Starter when you log in

In **Automation...**, choose **Enable / update login shortcut** and confirm. This adds a shortcut to the current user's Windows Startup folder, with no administrator privileges required.

It opens Program Starter in the tray; **it does not launch any profile automatically**. Use **Disable login startup** to remove the utility's own shortcut. Windows Startup Apps settings or organisational policy can still disable startup. Update the shortcut if you move the installation.

### Import and export configuration

- **Export configuration...** saves portable JSON containing application names, process paths, starter files, arguments, groups, profiles, order, delays, launch policies, lifecycle policies and the tray setting. It does not include view settings, launch logs or Windows login shortcuts.
- **Import configuration...** validates a v1, v2, v3 or v4 configuration, previews application/group/profile counts, and asks for confirmation before replacing the current list. Import is a replacement, not a merge.
- A separate timestamped backup is created before import, in the normal configuration directory. The usual previous-revision backup is retained too.
- Import never starts applications. Review executable paths and launch arguments after importing from another computer. Only import configurations you trust; exports may contain private paths or arguments.

In v2.4, export uses schema 4. Imports from older versions receive backward-compatible default lifecycle policies (and launch policies if necessary).

## Introduced in 2.1

This release focuses on interface and usability. The v2.0.1 launch queue, UAC re-entry guard, 60-second startup grace period, and launch logging are retained.

### Application list

- Application icons are extracted from a configured local monitored executable or starter file when possible. A generic icon is used if extraction fails.
- Search matches application names, process filenames, monitored paths, starter paths, groups and profiles. Multiple space-separated search terms must all match.
- The **Status** dropdown filters running, missing, starting or uncertain applications.
- Click a column header to sort ascending; click again to reverse the order.
- **Group by status** optionally groups the display into status categories.
- Tickmarks persist across filters and sorting. The selected row is retained when possible.

**Run checked (shown)** and **Run missing (shown)** apply only to applications visible under the current group, search and status filters. They retain configuration order. Launch profiles still use their own saved order, membership and delays. The tray's **Run missing (all groups)** ignores all main-window filters.

### Optional columns and resource information

Click **Columns...** to show or hide optional columns. Program and Status always remain visible. Drag column dividers to resize columns.

| Column | Meaning |
| --- | --- |
| Uptime | Time since the oldest accessible matching process started. |
| Memory (working set) | Sum of accessible matching processes' working sets, in MB. |

Uptime and memory are **off by default**. When enabled, they are collected only while the main window is visible. A dash means unavailable. Values are estimates of the matching process instances, not the total resource usage of an application plus all its child processes.

The launch queue does not collect metrics. Filename-only monitoring continues to avoid executable-path queries unless another configured path-specific entry requires the same filename.

### Right-click actions

Right-click an application to run it if missing, toggle its checkbox, edit it, change memberships, remove its configuration entry, or copy its configured starter/monitored path. Removal does not stop or uninstall the application. Launch and editing actions are protected while a queue is active.

### Appearance and saved view preferences

Choose **System**, **Light** or **Dark**. System uses the Windows application theme when starting Program Starter or when selected. Windows high-contrast settings take precedence. Native title bars, menus, column headers, scrollbars and some dialogs may retain Windows styling.

The separate preferences file stores theme, column visibility and widths, sorting, status grouping, and window size/position/maximized state:

```text
%LOCALAPPDATA%\ProgramStarter\ui.json
```

View preferences are saved when changed, when hiding to the tray and when exiting (column resizing and window geometry are saved on hide/exit). If a saved window is on a disconnected monitor, it is repositioned within an available screen. **Reset view** restores the default theme, column visibility, widths and sorting; it does not reset applications or memberships.

Search terms and active filters are intentionally not restored on restart.

## Configuration and backups

The configuration remains in the same location as v1:

```text
%LOCALAPPDATA%\ProgramStarter\programs.json
```

Before migration, a copy of the original configuration is saved as the appropriate versioned backup:

```text
%LOCALAPPDATA%\ProgramStarter\programs.json.v1.bak
%LOCALAPPDATA%\ProgramStarter\programs.json.v2.bak
%LOCALAPPDATA%\ProgramStarter\programs.json.v3.bak
```

This original backup is not overwritten by later changes. The normal `programs.json.bak` stores the previous configuration revision.

Schema 4 contains programs, groups, ordered profiles, tray setting, and per-application launch and lifecycle policies. Changes are validated and written atomically. If the configuration cannot be loaded or is a newer unsupported version, the utility does not overwrite it.

### Returning to v2.3

Fully exit v2.4, copy the current `programs.json` somewhere safe, then copy `programs.json.v3.bak` over `programs.json` before opening v2.3. Changes made after migration will not be present in the backup.

### Returning to v2.2

Fully exit the current version, copy the current `programs.json` somewhere safe, then copy `programs.json.v2.bak` over `programs.json` before opening v2.2. The backup is the pre-upgrade snapshot; subsequent changes will not be retained. If you upgraded directly from v1, there may be no v2 backup.

### Returning to v1

1. Fully exit v2.
2. Copy the new `programs.json` somewhere safe.
3. **Copy** `programs.json.v1.bak` over `programs.json` before launching v1.

The v1 backup contains only the pre-upgrade configuration; new v2 changes, groups and profiles will not be available to v1.

## Starting Program Starter

| Launcher | Purpose |
| --- | --- |
| `ProgramStarter.cmd` | Normal launcher (keeps a console for diagnostics). |
| `ProgramStarter-Hidden.cmd` | Optional launcher without a persistent visible PowerShell console. Use this for system tray operation; a brief flash may occur. If anything fails at startup, run the normal launcher. |

Do not run two copies at a time. V2 prevents multiple copies in the same Windows session; close v1 manually before upgrading.

### PowerShell execution policy

If Windows blocks the downloaded PowerShell files, inspect the scripts and unblock **all `.ps1` files** via **Properties > Unblock**, if present.

Alternatively, in PowerShell opened in the extracted folder:

```powershell
Get-ChildItem -Filter *.ps1 | Unblock-File
```

The launchers set `RemoteSigned` only for that PowerShell session, without changing the machine/user execution policy. Do not override a work-managed policy; ask your administrator if necessary.

## Program groups

Groups are categories for filtering your application list, not launch sequences. For example, create **Work**, **Gaming**, **Personal** or **Development**.

- **New group:** Name it and tick the applications belonging to it.
- **Edit group:** Rename it, add or remove applications.
- Select the group in the first dropdown to show just its members.
- **All programs** shows all configured apps. **Ungrouped** shows only those that do not belong to any group.
- **Run checked (shown)** and **Run missing (shown)** apply to the current view.
- Checkmarks persist when switching between group views, but hidden selections never launch from **Run checked (shown)**.
- Deleting a group does not remove applications or their profile memberships.

## Launch profiles

Profiles are independent, reusable ordered launch sequences. An app can belong to any number of groups and any number of profiles.

### Creating a launch profile

1. Click **New profile** and enter a name.
2. Tick the applications to include.
3. Select rows and use **Move up** / **Move down** to arrange the order. Only ticked rows are included and the sequence follows the list from top to bottom.
4. Select a row and set **Delay (sec)**, from 0 to 3600. The value is saved automatically in that row. Each profile has separate order and delays.
5. Save. Select the profile in the **Launch profile** dropdown and click **Run profile**.

### Example: Work Morning

| Order | Application | Delay before launch |
| ---: | --- | ---: |
| 1 | VPN | 0 seconds |
| 2 | Outlook | 10 seconds |
| 3 | Visual Studio | 5 seconds |

The delay is **before** launching the corresponding missing app. In v2.3 it begins after the previous step is processed (including any enabled readiness wait) and after this app’s prerequisites are ready. The first app may also have a delay.

Already running/starting apps are skipped without waiting on their delays. All apps are rechecked immediately before launch, including after a delay. An inaccessible/unverified path is skipped and reported rather than risking an unwanted duplicate.

The sequence uses a responsive timer, shows countdown/progress, and can be cancelled without stopping apps that were already launched. Errors are reported at the end and remaining steps continue.

Profiles run all their members irrespective of the selected group. Profile order/delay does not affect the ordinary checked or missing launches.

No Windows service or scheduled task is installed. The optional session watchdog can restart explicitly eligible applications if enabled; it is off by default.

## Moving existing programs

Highlight a program and click **Memberships**. It shows two independent checklists, one for program groups and one for launch profiles.

- Add to more memberships by ticking them.
- Move between memberships by unticking old entries and ticking new ones.
- Existing profile memberships keep their existing positions and delays.
- New profile memberships are appended at the end, with a 0-second delay. Use **Edit profile** to arrange order and delays afterwards.
- Removing a program from the main list removes its membership references in all groups/profiles; it does not stop or uninstall that application.

## Path-based process detection

The Program Editor has a **Monitored EXE path (optional)** field. This is separate from the **Starter file**, which can still be an `.exe`, `.cmd`, `.bat`, `.ps1`, `.lnk` or other launchable file.

If the monitored path is blank, detection uses filename only, like v1. If a path is supplied, both filename and full executable path must match (case-insensitively).

For example:

| Field | Value |
| --- | --- |
| Process filename | `demo.exe` |
| Monitored EXE path | `C:\Tools\VersionA\demo.exe` |
| Starter file | `C:\Tools\Launch-VersionA.cmd` |

This is distinct from `C:\Tools\VersionB\demo.exe`.

**Discover processes** now lists separate paths for processes sharing a name; where available, it prefills both starter and monitored paths. Check whether the actual app requires a shortcut, script, updater, or arguments.

The **Browse** button for **Monitored EXE path** fills the process filename too.

Path matching accepts `%ENVIRONMENT_VARIABLES%`. Versioned application paths can change after updates; edit the monitored path or use filename matching if appropriate. It does not distinguish users/profiles/command lines within the exact same executable. Symbolic links or equivalent alternative path representations may need the actual path from discovery.

If another process of the monitored filename has an inaccessible path (e.g. permission restriction) and no verified match exists, the status is **Path unknown**. These entries are never launched automatically. The utility continues to monitor processes within the current Windows session.

## System tray

The tray icon is present whenever Program Starter is running.

- **Hide to tray** hides the window while continuing live monitoring.
- Tick **Minimize and close to system tray** to make both the minimize button and window X hide the UI instead of terminating. This preference is saved. It is off by default (including migrated v1 configurations).
- Double-click the tray icon, or choose **Open Program Starter**, to restore it.
- Right-click the icon to run all missing configured apps across all groups, run a specific launch profile, cancel a launch queue or exit.
- The tray icon may be in the Windows hidden-icons overflow (up arrow).
- **Exit program** / tray **Exit** quits the utility completely. Started apps remain running. If a queue is active, exit requires confirmation.

## Limitations

Detection is based on presence of a process, not readiness or responsiveness. A successful launch request does not guarantee the target is running.

The configurable launch grace period (default 60 seconds) prevents quick repeat launch requests against the same detection target. UAC prompts may appear for applications that require elevation.

Windows may suppress tray notifications; launch errors remain available on reopening the window.

## Optional tests

Run `Test-ProgramStarter.cmd` to perform PowerShell syntax checks and configuration/detection regression tests on Windows. The v2.4.1 suite also creates a disposable WinForms list control and exercises repeated theme toggles, group/status changes and checkbox preservation without launching any managed applications.

Tests cover migration, memberships, the UAC re-entry guard, view preferences, filtering, sorting, opt-in process metrics, CLI selection, portable configuration and simulated single-instance command dispatch, v2/v3-to-v4 policy migration, dependency validation, opt-in window checks, bounded queue waits no repeated launch on readiness timeout, lifecycle protection, watchdog debounce and caps, restart acknowledgement and graceful-close queue simulation. They use a fresh temporary directory, simulated processes and no real application launches. They do not read or write your real configuration.

For GUI testing, create temporary groups/profiles, add the same app to both, set different delays for each, run a profile with a missing test app, cancel a countdown, and check that the tray restoration works.

For v2.3 GUI testing, configure a harmless test app as a prerequisite, try an unavailable readiness condition, run a profile and verify the dependent app is skipped on timeout. Then satisfy the condition and run again. Check the history, cancellation and UAC behaviour.

For v2.4 GUI testing, use a harmless disposable test app with an exact executable path. Confirm normal close/restart, cancellation, a shared-profile stop skip, watchdog recovery and the duplicate-instance restart prompt. Test ExitLag only with watchdog off initially.
