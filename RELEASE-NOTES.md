# Program Starter v2.4.1

Maintenance release for v2.4.

## Fixed

- Fix a WinForms list-item ownership exception when switching Appearance between System, Light and Dark while status grouping is enabled.
- Rebuild detached rows and fresh status groups when applying theme changes or moving rows between status groups.
- Avoid assigning groups to existing hosted rows during normal refreshes.
- Retain application checkmarks, selected row and scroll position where available during rebuilds.
- Capture appearance and status-group errors in the existing launch log instead of allowing an unhandled UI event exception.

## Compatibility

Configuration remains schema 4. No migration or settings reset is required when upgrading from v2.4. Launch policies, watchdog, graceful stop/restart, restart prompts and UAC safeguards are unchanged.

## Tests

Add a disposable WinForms ListView regression test covering repeated System/Light/Dark changes, status transitions, grouping toggles, row uniqueness and checkbox preservation. The test does not launch configured apps.

## Upgrade

Exit the existing instance (or follow the existing-instance restart prompt), replace all distribution files with v2.4.1 and start Program Starter again.
