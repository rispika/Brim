# Changelog

Brim follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](VERSIONING.md).

## [Unreleased]

## [1.1.3] - 2026-12-18

### Fixed

- Explain the typical macOS recharge range and why heavy loads can drain the battery on AC, without showing Brim’s Sailing range for native limits.
- Keep native charging status steady when a resting battery reports a small power draw.

## [1.1.2] - 2026-12-13

### Fixed

- Preserve calibration limits across pauses and restarts, restore wall power during paused discharge and freeze hold timers.
- Stabilize profiles after wake, apply edits immediately and validate power ranges.
- Preserve app access on upgrades, retry launchd startup and clear native charging policies on uninstall.
- Stop hidden Dashboard polling, enable chart retries, protect system apps from Quit and show supported slider stops.
- Compare prereleases correctly, link to GitHub updates and mark a single active USB PD profile in reports.
- Improve Shortcuts and Raycast errors, CLI conflict reporting and widget freshness indicators.

## [1.1.1] - 2026-12-13

### Fixed

- Turning off Sailing Mode now persists and round-trips through settings bundles.
- PD Doctor checks offered power and sustained demand before warning about a low contract.
- Ready By finishes at the target, respects active overrides and offers supported limits.
- All-day trips use a local morning departure. Hidden suggestions and collapsed accessories no longer consume space or trigger battery scans.
- Imports preview localized values and conflicts, roll back scheduling failures and refresh Low Power Mode.
- Daemon feedback, permission errors, health card layout, temperature units and localized dates now follow app settings.

## [1.1.0] - 2026-12-13

### Added

- Wave 1 introduced charging utility conflict detection, configurable low-battery
  alerts and confirmation before calibration to prevent accidental discharge.
- Wave 2 added ordered charging profiles for adapters, displays and Wi-Fi without
  requesting location access. Ready By schedules a one-time top-up, and calibration
  reminders leave the decision to start with you.
- Wave 2 also added USB-C power link checks, a year of battery health summaries,
  a Raycast extension and a WidgetKit integration target.
- Wave 3 added opt-in, on-device calendar suggestions and Bluetooth accessory
  battery monitoring. Review configuration changes before importing JSON, and
  export settings with Wi-Fi names removed.
- Wave 3 introduced a standardized hardware compatibility report for community
  submissions.

### Changed

- Wave 1 tightened permissions for privileged operations and improved clean
  uninstall to remove Brim’s local data and background service.

[Unreleased]: https://github.com/rispika/Brim/compare/v1.1.3...HEAD
[1.1.3]: https://github.com/rispika/Brim/compare/v1.1.2...v1.1.3
[1.1.2]: https://github.com/rispika/Brim/compare/v1.1.1...v1.1.2
[1.1.1]: https://github.com/rispika/Brim/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/rispika/Brim/compare/v1.0.0...v1.1.0
