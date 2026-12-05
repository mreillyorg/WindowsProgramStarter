# Program Starter v2.4

Application lifecycle management for Windows 11.

## Added

- Both launchers prompt to restart an existing instance when opened without arguments, including hidden-console mode.
- Graceful single-instance shutdown handshake: wait for the resident instance to exit before launching the replacement. Existing managed apps stay running.
- Optional `-RestartIfRunning` for explicit command-line invocations. Unattended shortcuts, profile launches and check-only operations retain their existing behaviour.
- Per-application lifecycle policies: stop timeout, stop/restart protection and watchdog eligibility.
- Graceful stop and restart commands on application context menus.
- Reverse-order profile shutdown with shared-app protection.
- Opt-in session watchdog: monitor previously running apps and request recovery after sustained disappearance, with one attempt per running cycle and a three-request hourly cap.
- Lifecycle and watchdog events in launch history.

## Safety and compatibility

- Stop uses normal window closure, never force-kills; exact executable paths are required. Ambiguous, inaccessible, protected and still-needed apps are skipped.
- Restart of an app waits for verified process exit and uses the existing dependency-aware launch queue.
- Restarting Program Starter is refused while a queue, modal dialog or startup grace period is active.
- Watchdog is disabled on every new session and paused by configuration changes or deliberate stop/restart. The default launch behaviour and UAC protections remain unchanged.
- For a resident v2.2/v2.3 instance, the new launcher prompts for manual tray exit because those releases lack the graceful-exit command.

## Migration

Configuration schema 4 automatically migrates v1–v3 configurations with versioned backups, preserving applications, launch policies, groups, profiles, delays, and interface preferences. New lifecycle features are opt-in. Import supports all four schema versions; exports include lifecycle policies.

## Upgrade

1. Extract all files, including the new lifecycle module.
2. Fully exit the old instance or follow the launcher prompt.
3. Start with either launcher (use the hidden one to avoid a persistent console).
4. Optionally configure lifecycle policies.

## Tests

The included Windows regression suite adds schema migration, overlap/shared protection, watchdog rate limiting, restart acknowledgement, busy-instance rejection, and simulated graceful stop/restart tests. Windows GUI and real close/UAC behaviour require testing on Windows.
