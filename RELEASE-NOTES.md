# Program Starter v2.3

Intelligent launch management for Windows 11.

## Added

- Per-application launch policies accessible through **Launch policy...** and the application context menu.
- Prerequisite dependencies using stable application IDs, with cycle, self-reference and missing-reference validation.
- Configurable startup grace periods, prerequisite timeouts and readiness timeouts.
- Optional readiness conditions: matching process, main window, Windows service, local TCP port and local file/folder.
- Optional waiting for application readiness before progressing through a launch queue.
- Launch history viewer showing recent queue, dependency, readiness and launch events.

## Improved

- Profile, group, checked-app and command-line launches share the same dependency-aware queue.
- Dependency failures skip the affected launch and report errors rather than retrying; other steps can continue.
- Retains independent profile order and delays and rechecks prerequisites after a delay.
- Deleting an application removes dependency references as well as memberships.
- Retains the UAC re-entry guard, pending reservation before ShellExecute, 60-second default grace, single-instance forwarding, and path-aware process detection.
- Readiness checks are opt-in and never trigger monitoring-based restarts.

## Configuration migration

Configuration schema advances to version 3. Existing v1/v2 files migrate automatically; the original is retained as `programs.json.v1.bak` or `programs.json.v2.bak`. Existing independent group/profile memberships, stable IDs, startup delays, paths, and tray settings are preserved. No new dependency or readiness wait is enabled by default.

Portable configuration import supports schema versions 1, 2 and 3; exports include launch policies. Existing UI preferences remain separate.

## Upgrade

1. Exit the existing Program Starter completely, including the tray icon.
2. Extract and replace all distribution files, including the new `ProgramStarter.Launch.ps1`.
3. Open `ProgramStarter-Hidden.cmd` (or the normal console launcher).
4. Optionally configure launch policies on selected applications.

## Tests

The included `Test-ProgramStarter.cmd` runs the PowerShell syntax and isolated regression suite, including migration, dependency validation and mocked queue progression. No real applications are launched by the test suite. Windows GUI and UAC behaviour should be verified on the target machine.
