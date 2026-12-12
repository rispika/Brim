# Changelog

Brim follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](VERSIONING.md).

## [Unreleased]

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

[Unreleased]: https://github.com/rispika/Brim/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/rispika/Brim/compare/v1.0.0...v1.1.0
