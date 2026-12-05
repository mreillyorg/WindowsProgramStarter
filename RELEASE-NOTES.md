# Window Program Starter v2.1

This release focuses on improving the application interface, organisation and usability, building on the stable v2.0.1 launch engine.

## New features

### Application list

- Display application icons extracted from configured executable or starter files, with a generic fallback.
- Search by application name, process filename, monitored path, starter path, group or launch profile.
- Filter applications by running status.
- Sort the application list by clicking column headers.
- Optionally group applications by running status.
- Preserve checked applications across sorting and filtering.
- Display the number of configured, visible, checked, running, missing, starting and uncertain applications.

### Application context menu

Right-click an application to:

- Launch it if it is not already running.
- Toggle its checkbox.
- Edit its configuration.
- Manage its group and profile memberships.
- Remove its configuration entry.
- Copy its starter or monitored executable path.

### Optional resource information

- Add an uptime column showing the age of the oldest accessible matching process.
- Add a memory column showing the combined working-set usage of accessible matching processes.
- Keep both resource columns disabled by default to minimise process inspection.
- Collect these metrics only when enabled and the main window is visible.

### Appearance and customisation

- Add Light, Dark and System appearance modes.
- Allow optional columns to be shown or hidden.
- Remember column widths, visibility, sorting and status grouping.
- Remember the window's size, position and maximised state.
- Reposition the window if its previously used monitor is unavailable.
- Add a **Reset view** action to restore default view preferences.

View preferences are stored separately in `%LOCALAPPDATA%\ProgramStarter\ui.json`. Native Windows controls may retain their system appearance in Dark mode.

## Launch behaviour and compatibility

- Preserve the UAC re-entry protection, 60-second launch grace period and diagnostic logging introduced in v2.0.1.
- Retain existing application configuration, groups, launch profiles, startup orders and delays.
- Limit **Run checked (shown)** and **Run missing (shown)** to applications visible under the current filters.
- Keep configured launch-profile order independent of display sorting and filtering.
- Keep tray-wide bulk launching independent of main-window filters.
- Continue to avoid optional resource inspection during launch checks.

## Internal improvements

- Add `ProgramStarter.UI.ps1` for interface preferences, filtering, sorting, theming and resource presentation.
- Extend regression tests for preference round-trips, filtering, numeric sorting and opt-in process metrics.
- Retain the configuration migration and launch engine from the previous release.
- Retain Markdown documentation only and add this release notes file.

## Upgrading

1. Completely exit the previous version, including any system tray instance.
2. Extract all files from the v2.1 release into the Program Starter directory.
3. If updating an existing installation, the old `README.txt` can be removed; `README.md` replaces it.
4. If Windows blocks the downloaded files, review them and run the following from PowerShell in the extracted directory:

   ```powershell
   Get-ChildItem -Path . -Recurse -File | Unblock-File
   ```

5. Start `ProgramStarter.cmd` or `ProgramStarter-Hidden.cmd`.

No configuration migration is required when upgrading from v2.0 or v2.0.1.

## Requirements

- Windows 11
- Windows PowerShell 5.1 (included with Windows)

No additional software dependencies are required.

## Testing

Static source checks and archive integrity checks have passed. The included Windows regression tests can be run using `Test-ProgramStarter.cmd`; GUI and PowerShell runtime verification of v2.1 is still pending.
