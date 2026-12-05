# Window Program Starter v2.2

This release adds automation and integration features while preserving the existing launch queue, UAC protections, live monitoring, program groups and launch profiles.

## New features

### Command-line interface and single-instance integration

- Launch a named profile or a profile identified by its stable configuration ID.
- Start missing applications belonging to a named group or all configured applications.
- Start Program Starter directly in the system tray.
- Query application status without launching anything, with optional JSON output and documented exit codes.
- Forward commands to an already-running Program Starter instance instead of starting a separate launch engine.
- Reject competing launch requests while a queue or modal dialog is active, and discard expired local command requests.

### Desktop profile shortcuts

- Create Windows desktop shortcuts directly from the new **Automation...** dialog.
- Use stable profile IDs so shortcuts continue to work after profile renaming.
- Open the utility in the tray when needed and reuse the running instance when available.

### Windows login startup

- Opt in to starting Program Starter in the system tray when logging into Windows.
- Enable, update or remove the current user's Startup-folder shortcut.
- No applications or profiles are launched automatically by this option.

### Configuration portability

- Export programs, groups, ordered profiles, delays and tray preferences to JSON.
- Import validated v1 or v2 configuration files with confirmation.
- Create a separate pre-import backup before replacing the existing configuration.
- Imports do not launch applications.

## Compatibility and safety

- Existing v2.1 configuration and view preferences remain compatible.
- Command-line launches use the same queue and 60-second startup grace period as the GUI.
- Retain the v2.0.1 UAC re-entry guard and diagnostic launch logging.
- Preserve the separate visible-console and hidden-console launchers, now with argument forwarding.
- Keep optional uptime and memory monitoring out of launch checks.
- No Windows service or elevated scheduled task is installed.

## Upgrading

1. Fully exit the previous instance (including the tray icon).
2. Extract every file from the release package, including the new `ProgramStarter.Automation.ps1`.
3. Review and unblock the downloaded scripts if required.

   ```powershell
   Get-ChildItem -Path . -Recurse -File | Unblock-File
   ```

4. Start `ProgramStarter-Hidden.cmd` or `ProgramStarter.cmd` as usual.

No new configuration migration is required when upgrading from v2.0, v2.0.1 or v2.1.

See `README.md` for command-line examples, exit codes and automation details.

## Testing

The release includes expanded regression tests for command selection, portable configuration, pre-import backups, read-only status checks and simulated single-instance command delivery. Static source and archive checks have passed; Windows runtime verification remains pending.
