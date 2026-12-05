# Program Starter 2.1

**Requirements:** Windows 11 / Windows PowerShell 5.1 (included with Windows).

## Upgrade from 1.0

1. Close the original Program Starter window completely.
2. Extract the ZIP into a folder (e.g. `C:\Tools\ProgramStarter-v2`).

   Alternatively, replace the old launcher and script with **all files** in the ZIP. The `ProgramStarter.Core.ps1` and `ProgramStarter.UI.ps1` files are required.
3. Double-click `ProgramStarter.cmd`.
4. Your original applications, filenames, launch commands, arguments, and working directories are retained. Migration happens on first startup. They initially appear under **All programs** and **Ungrouped**; no group or profile memberships are assumed.

## Upgrade from 2.0 or 2.0.1

Close Program Starter completely (including the tray icon) and replace the files. Your existing v2 configuration remains compatible. No new application configuration migration is required.

### UAC and slow-starting applications

The launch queue is paused while a launch request is in progress. Pending status is reserved before invoking Windows, and the 60-second startup grace period begins when the request returns. Filename-only monitoring no longer reads executable paths. Monitoring does not restart closed apps.

The local `launch.log` in the configuration folder records `REQUEST`, `RETURNED`, and `FAILED` events without starter paths or arguments. If multiple elevation prompts occur with only one request, examine whether the application or its starter is invoking elevation itself. Do not disable UAC.

## What's new in 2.1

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

Before migration, a copy of the original v1 configuration is saved as:

```text
%LOCALAPPDATA%\ProgramStarter\programs.json.v1.bak
```

This original backup is not overwritten by later changes. The normal `programs.json.bak` stores the previous configuration revision.

The v2 configuration contains the programs, groups, ordered profiles, and tray setting. Changes are validated and written atomically. If the configuration cannot be loaded or is a newer unsupported version, the utility does not overwrite it.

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

If Windows blocks the downloaded PowerShell files, inspect the scripts and unblock **all four `.ps1` files** via **Properties > Unblock**, if present.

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

The delay is **before** launching the corresponding missing app, measured from processing the previous step (a launch request, not readiness). The first app may also have a delay.

Already running/starting apps are skipped without waiting on their delays. All apps are rechecked immediately before launch, including after a delay. An inaccessible/unverified path is skipped and reported rather than risking an unwanted duplicate.

The sequence uses a responsive timer, shows countdown/progress, and can be cancelled without stopping apps that were already launched. Errors are reported at the end and remaining steps continue.

Profiles run all their members irrespective of the selected group. Profile order/delay does not affect the ordinary checked or missing launches.

No background restart, service, or Windows login task is installed.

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

The existing 60-second launch cooldown prevents quick repeat launch requests against the same detection target. UAC prompts may appear for applications that require elevation.

Windows may suppress tray notifications; launch errors remain available on reopening the window.

## Optional tests

Run `Test-ProgramStarter.cmd` to perform PowerShell syntax checks and configuration/detection regression tests on Windows.

Tests cover migration, memberships, the UAC re-entry guard, view preference round-trips, filtering, sorting and opt-in process metrics. They use a fresh temporary directory, simulated processes and no real application launches. They do not read or write your real configuration.

For GUI testing, create temporary groups/profiles, add the same app to both, set different delays for each, run a profile with a missing test app, cancel a countdown, and check that the tray restoration works.
