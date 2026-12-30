# Changelog

All notable changes to `pxs-speedtest-v3` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [3.2.1] - 2026-12-30

### Changed
- Promoted the standalone v3 CLI to stable. Measurement and export behavior is unchanged.

### Fixed
- The offline smoke suite now checks the exact `--version` output against the executable’s version declaration. A stale test expectation caused valid v3.2.0 builds to fail validation.

## [3.2.0] - 2026-12-30

### Added
- Standalone public repository scaffolding (`LICENSE`, `CHANGELOG.md`, `CONTRIBUTING.md`, `SECURITY.md`, `.gitignore`, and GitHub Actions CI workflow).

## [3.1.1] - 2026-12-30

### Added
- Compact interactive summary frame shown before clearing, displaying effective endpoint, mode, QoS, Autorate state, throughput, signed mean RTT deltas, loss, and CPU overhead.
- Distinct double-rule report banners for both compact (`pXs-Speedtest v3.1.1 | Test Completed`) and detailed (`pXs-Speedtest v3.1.1 | Detailed Test Report`) views.
- Dedicated idle-only summary table with `Target`, `Min`, `Avg`, `Max`, and `Loss` (no `N/A` Loaded/Delta placeholders).
- Separate `Download` and `Upload` tables for sequential runs.
- Semantic ANSI coloring for latency bands, signed bufferbloat deltas, and packet loss, plus `--no-color` support.
- `coreutils-sleep` preflight verification for fractional sub-second sleep support on OpenWrt/BusyBox.

### Changed
- Shared completion timestamp across compact and detailed interactive report views.
- Removed redundant `Version` row from `[ Test Configuration ]` in interactive detailed reports.
- Improved vertical spacing before completion status and menu prompts (`[D] Detailed Report   [Q/Enter] Exit`).
- Updated offline regression suite (`tests/smoke.sh`) to isolate compact preview files from sequential publication assertions.
