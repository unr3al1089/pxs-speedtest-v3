# pXs-Speedtest v3.2.0 Beta

<p align="center">
  <img src="docs/pxs-speedtest-v3-git.jpeg" alt="pXs-Speedtest Infographic" width="100%">
</p>
<h1 align="center">pXs-Network | Speedtest v3</h1>
<p align="center">
  <strong>Silence the Spike. Own the Edge.</strong><br>
  Engineered for low latency. Validated by data.
</p>
<p align="center">
  <code>OpenWrt</code> · <code>pXs-Speedtest v3</code> · <code>HTML / CSS / JavaScript</code> · <code>CSV / JSONL / JSON</code>
</p>

iperf3-based OpenWrt / BusyBox ash diagnostics with a standalone renderer and optional centralized logging.

The earlier `pxs-speedtest/v3` and v2 directories are separate; this directory contains the standalone beta.

pXs-Speedtest v3 does not support the legacy `-auto` option. Update existing scripts and scheduled jobs to call `pxs-speedtest-v3` directly.

## Acknowledgments

I built pXs-Speedtest to help me tune [QoSmate](https://github.com/hudra0/qosmate) on x86_64 routers running OpenWrt. Comparing throughput and latency under load before and after each change made it easier to understand how individual QoS rules and rate limits affected network performance.

pXs-Speedtest has evolved alongside QoSmate and runs independently of it. My thanks to hudra0 and the QoSmate contributors for the work that inspired this tool and shaped how I approach QoS tuning.

## Installation

Use the repository's `pxs-app-installer` menu to preflight, smoke-test and install the v3 executable. Alternatively, from this directory:

```sh
sh install.sh --check
sh install.sh --status
sh install.sh --diff
sh tests/smoke.sh && sh install.sh --install
```

**Production installation gate:** `sh tests/smoke.sh` must exit successfully before installation. The central installer enforces preflight, smoke success and explicit confirmation. The standalone `install.sh --install` action does not run the smoke suite itself, so run the test first when installing directly.

The installer stages and verifies the executable in `/root/pxsnet/bin` (override with `PXS_APP_BIN_DIR`), preserves the previous version as a hidden backup and activates the verified copy. It seeds the native UCI configuration only if absent. It does not run a measurement, install packages, change cron or services, deploy web assets, or touch measurement history. `--diff` is a read-only executable comparison. Install the required runtime dependencies separately; the installer checks source syntax, not runtime readiness.

## Read-only checks

From the repository root:

```sh
cd pxs-speedtest-v3
ash -n ./pxs-speedtest-v3
uci -c "$PWD/config" show pxs_speedtestv3
PXS_CONFIG_FILE="$PWD/config/pxs_speedtestv3" ash ./pxs-speedtest-v3 --check
```

The native UCI package is `/etc/config/pxs_speedtestv3`. Installation validates and copies the old `/root/pxsnet/configs/pxs-speedtest` if present and the native file is absent; otherwise it seeds the new template. Existing native configuration is never overwritten. The legacy file remains for older callers and rollback. A successful migration can remain in place if subsequent executable activation fails. The executable uses the legacy path only when the new file is absent and no explicit `PXS_CONFIG_FILE` override is supplied. Custom executable destinations skip configuration installation unless `PXS_SPEEDTEST_CONFIG_DIR` is explicitly supplied; `PXS_SPEEDTEST_LEGACY_CONFIG` overrides the migration source.

Result export is disabled by default; pass `--export` to enable it for a run. `--no-export` disables it for a run. The UCI `export.enabled` setting can still enable export persistently, and existing configurations are preserved, so an existing value of `1` continues to enable export unless `--no-export` is supplied. Export directory and format options do not enable export by themselves.

### Automatic pre-test latency and bufferbloat

Concurrent and sequential throughput tests collect a 15-second pre-test baseline by default using all configured ping targets in parallel, including unattended runs. The baseline is collected once before load, retained across endpoint fallback, and compared independently against each successful loaded phase. The terminal reports signed loaded-minus-baseline average, median and P90 RTT differences, reply counts and loss for each target. Missing replies produce N/A, not zero. Negative differences are retained. The baseline is a pre-test observation, not proof the network was idle; other traffic, small sample sizes and long fallback delays can affect comparisons.

Packet loss is reported only when valid transmitted and received counters are available; missing or inconsistent counters remain N/A. The script and its child commands use the C locale to keep ping parsing and numeric output independent of the caller's locale; the caller's shell is unchanged.

- `-t SECONDS` changes throughput duration, not automatic baseline duration. In idle-only mode it still controls idle duration.
- `--idle [SECONDS]` explicitly enables the existing idle phase and uses the configured `idle_duration` if no duration is provided; `--idle-only [SECONDS]` retains its existing contract.
- `--no-idle` disables the baseline for a throughput run. Optional UCI settings `auto_baseline` (default 1) and `baseline_duration` (default 15) control automatic collection. Existing configurations are not rewritten; an explicit `baseline_duration`, including an existing value of 10, remains in effect. Legacy `test_idle=0` uses the automatic baseline; `test_idle=1` preserves explicit `idle_duration`. Set both `test_idle=0` and `auto_baseline=0` for persistent opt-out.
- CSV and JSONL retain their existing schemas: idle and loaded phases share a run ID; performance sidecars retain per-phase samples. Measurement Details derives deltas from the recorded phases, including older paired records. A standalone idle measurement has no loaded delta; unpaired history remains readable.

The interactive bufferbloat report uses the existing RTT and loss palette. Signed RTT increases use green (≤5 ms, including negative deltas), cyan (≤10 ms), orange (≤20 ms), red (≤50 ms), and bright red (>50 ms). These are display thresholds, not standardized grades. Missing values are muted; redirected and `NO_COLOR` output remains plain text.

### Host and port fallback

The configured primary host, preferred port and existing port range retain precedence. Host fallback is disabled by default and requires port fallback. Set `option iperf_host_fallback_enabled '1'` in `config speedtest 'general'` and use ordered `list iperf_fallback_hosts 'hostname'` entries. Migrated files without these settings use the built-in defaults; the new template lists all four hosts. An explicitly empty list value selects no alternates. At most eight list entries are accepted; repeated hosts and the primary host are skipped, ignoring DNS name or IPv6 address case while preserving IPv6 zone ID case.

```sh
pxs-speedtest-v3 --host-fallback
pxs-speedtest-v3 --no-host-fallback
```

Automatic fallback advances only when the diagnostic matches iperf3's initial-connection `IECONNECT` refusal or `ACCESS_DENIED` (`the server is busy running a test`). Recognized DNS and routing diagnostics take precedence over a retry match; other unrecognized diagnostics stop the run. iperf3 can append an errno-derived message to a name-resolution failure instead of the resolver error, and the wording can vary by platform. The observed `Resource temporarily unavailable` form stops fallback, but a DNS failure reported indistinguishably from an `IECONNECT` refusal cannot be identified as DNS by this text-based classifier. A bare refusal or a refusal while receiving a control message (`IERECVMESSAGE`) is not enough to retry. Connection resets, peer closes and `Socket not connected` also stop the run because their diagnostics alone do not establish that no transfer began. Invalid results and staging/publication failures remain terminal.

After all eligible primary ports fail with a retryable error, the next host is tried. Known alternate ranges (maintainer-tested): Leaseweb NYC 5201–5210, Clouvider NYC/Ashburn 5200–5209, Hostkey 5201–5209, Nocix 5201–5205. Unknown configured alternates inherit the primary range. An alternate starts on the preferred port if it lies within its range, otherwise on the first port. Each new invocation starts from the original primary; no configured settings are modified. Exports identify the successful loaded-phase host and port. Sequential tests repeat both directions on the same replacement endpoint, discarding loaded results from the previous endpoint while retaining the idle baseline. If a measurement fails and no endpoint completes, neither the idle baseline nor an incomplete set of loaded phases is published. Cross-server throughput can vary; preserve server identity when comparing history.

The detailed report keeps the configured port separate from the effective port selected for the run. It reports one concise status per endpoint attempt, then shows a fresh resolved configuration and final benchmark report with the successful host/port; selecting a fallback never writes UCI configuration. Fallback discards transient reports from earlier endpoints. If the run ultimately fails after a sequential phase partially completes, summaries from the final endpoint attempt remain with that attempt's failure reason. The final report labels an incomplete endpoint as `Last Attempt`, not `Selected Server`, and leaves the effective port unestablished. No separate connection-only iperf3 probe is added: the endpoint is confirmed by the successful measured phase so server load and benchmark timing are not changed.

To enable persistent fallback after migration:

```sh
uci set pxs_speedtestv3.general.iperf_host_fallback_enabled='1'
uci commit pxs_speedtestv3
```

To customize the list, edit `/etc/config/pxs_speedtestv3` using the new template as a reference. An absent list retains built-in defaults.

`--check` reports configuration and dependencies without running a speedtest, writing results or changing QoSmate. `--debug` displays configuration and debug information, then exits before measurements. QoSmate and tc are optional. Check-only and unattended invocations never prompt or install packages: missing required dependencies fail immediately, while missing optional dependencies warn and continue. Interactive measurements retain the existing installation prompts for iperf3, jq and tc.

Use `--no-color` to disable all ANSI styling, including when stdout is an interactive terminal. Existing arguments can be combined with it. Color remains enabled by default only for a suitable terminal and when `NO_COLOR` is unset. The script clears a terminal only for a successful interactive colored run; redirected, piped, cron, silent, `--no-color`, and failed runs are not cleared, so diagnostics remain available to automation. CSV, JSONL, and performance exports remain separate from CLI presentation.

On OpenWrt, the dependency check requires the `coreutils-sleep` APK and verifies that the active `sleep` command accepts fractional seconds. Install it separately with `apk add coreutils-sleep`; if the check still fails, verify which `sleep` the shell resolves. The package check is skipped outside OpenWrt. The check never installs the package.

During an interactive test, the autorate runtime panel appears directly above the progress bar or countdown only when autorate is enabled. It reads one state snapshot per refresh (0.5 seconds where fractional sleep is available, otherwise 1 second), handles missing/incomplete state, and retains the last frame on success. Failed attempts erase their frame before fallback. Idle-only runs collect QoSmate and Autorate metadata while keeping the configuration panels hidden. `--check` still shows a single snapshot when Autorate is enabled; cron, silent and redirected test output omit the live panel. Narrow terminals use the ordinary timer or no animation. Keep the terminal size stable during a test. State uptime is system uptime recorded with the snapshot, not elapsed time since the daemon started. Rate displays use integer Mbps at 1,000 kbps and above; lower rates remain in Kbps.

### Reading a completed test

The compact **Test Completed** view and **Detailed Test Report** share a versioned banner and one completion timestamp. The detailed view keeps configuration and measurements in separate sections. The summary shows the effective endpoint, mode, QoS snapshot, measured rates and CPU overhead when applicable.

With a baseline, the table compares idle and loaded mean RTT in milliseconds. Delta is loaded minus idle and Loss is the loaded phase's packet loss. Sequential runs show separate download and upload tables. Idle-only and loaded-only runs show the minimum, mean, maximum and loss for that phase. Missing observations appear as `N/A`. The colors follow the detailed report's latency and delta thresholds.

- Press **D** and Enter to view the full report, including **Idle Latency Results** and **Loaded Latency Results** with direction labels. Enter advances a page and **Q** followed by Enter stops paging. Long lines may wrap on narrow terminals.
- Press **Q** and Enter, or just Enter, to exit the summary.
- Use `--verbose` to print the detailed report directly without a menu. This flag does not change export settings.
- Failures, cron, silent mode, redirected input or output and dumb terminals bypass the menu. The detailed report retains diagnostics and uses explicit phase labels. Color and clearing continue to respect `--no-color` and `NO_COLOR`.

## Optional centralized logging

I use `pxs-logger` when it is executable on PATH. Its normal destinations, caller-selected `PXS_LOGGER_NAME` and severity settings still apply. The dependency panel reports executable availability without writing a test record. The installer does not require the logger.

If the logger is missing, non-executable or returns a failure, v3 handles the affected record internally. With redirected output it writes one plain line to stderr, for example `[pXs-Speedtest-v3] [error] iperf3 port must be between 1 and 65535`. Keep stderr separate from stdout when collecting results. With both streams attached to terminals the existing BLACKWALL display supplies diagnostics without duplicate log lines. The fallback creates no files and provides no persistent logging. A failed logger is retried on the next event.

The shared defaults are `LOG_WARNINGS=0`, `LOG_ERRORS=1`, `LOG_CRITICAL=1`, `LOG_NOTICE=0`, and `LOG_INFO=0`; caller overrides are preserved. Actual persistence follows pxs-logger's own level policy. Lifecycle and successful results use the normal LOG level, including run IDs, phase start/end, throughput, port attempts/retries, publication, cancellation and final status. Existing diagnostics use INFO/WARNING/ERROR/DEBUG as appropriate. Messages are normalized to one line and escaped for the logger's printf formatting. The logger is called outside the live display and sampling loops; failed logger calls do not change the test status or prevent cleanup. No extra log writes are made by `--check`, `--help` or `--version`.

The offline smoke suite isolates the logger on a private PATH for working, missing, non-executable and failing cases. It verifies validation and backend exit codes, throughput values, CSV, JSONL, companion output and dashboard JSON using synthetic measurements.

## Autorate measurement results

When QoSmate autorate is enabled, each idle or throughput phase collects read-only observations of its runtime state. Sampling is independent of the interactive display and continues in silent, cron and redirected runs. The poll interval is 0.5 seconds where supported (1 second otherwise); this is not the daemon's own control-loop interval or necessarily its state-file publication cadence. Repeated observations may refer to the same daemon update. Missing or malformed snapshots are skipped, as are state snapshots older than five seconds or more than one second ahead of system uptime. The runtime panel identifies stale state as unavailable instead of displaying out-of-date rates.

The post-test **QoS Autorate Results** table reports minimum, P10, median, average, P90 and maximum for shaping and achieved rates (Mbps), current and baseline latency (ms), upstream/downstream utilization (%), and signed latency delta (current minus baseline, ms). Percentiles use nearest rank, with the median averaging the middle pair for even sample counts.

When performance export is enabled, the phase JSON additionally contains an optional `autorate` object with `sample_interval_seconds`, `observation_count`, per-metric `summary`, `sample_columns` and `samples`. Each sample row includes elapsed monotonic seconds, daemon state uptime, normalized metrics and signed latency delta. CSV and JSONL history now also record an explicit `autorate_state` (`on`, `off`, or `unknown`); the performance JSON records the same field. This is configuration state, not an assertion that the daemon's state file was available. Existing CSV history is migrated with a timestamped `.pre-autorate.*.bak` backup; earlier 31- and 40-column layouts remain supported, and older records without explicit state become `unknown`. JSONL remains append-only. The dashboard renders the new object as phase-selectable statistics and elapsed-time charts. With autorate disabled, no collector, results table or `autorate` telemetry object is produced; only the state flag is retained for comparison. Failed or interrupted phases discard their observations and do not publish them.

## Web results dashboard

The `speed-results/` directory contains the standard and LuCI history dashboards, Measurement Details and the existing LibreQoS integration. Both history views accept CSV or JSONL (or merge both by run, phase and epoch), show only iperf3 measurements, and provide an Autorate state filter plus ON/OFF comparison of loaded-phase means. Older measurement history is not deleted or relabeled as iperf3; historical rows without recorded state remain Unknown. The details page can identify enabled Autorate in older supplemental performance JSON containing the telemetry object.

The widened Measurement Details report uses up to 2400 CSS pixels on desktop, with responsive grids and a separately constrained banner. When Autorate is enabled and performance export is selected, each successful phase sidecar includes an `autorate_config` snapshot of the UCI values read at test startup. It records the configured rates, base/min/max rate policies (fixed kbps or automatic percentages), control interval, reflectors, logging and history settings, thresholds, refractory waits and adjustment factors. The report shows this snapshot under Recorded test information, never current router settings. Older enabled measurements without a configuration snapshot display an explicit unavailable notice; disabled measurements omit the panel. Missing numeric settings remain null rather than being invented. The CLI's existing auto-rate default policy descriptions are preserved.

The details page includes all nine Autorate distribution rows and five elapsed-time charts: upload and download shaping versus achieved rates, current versus baseline latency, upload/download utilization, and signed latency delta. The phase selector displays only enabled phases, and missing samples are never replaced with zero. All plots are local SVG; no external chart library is required.

To deploy, copy the four HTML files and two JavaScript files from `speed-results/` to `/www/speed-results/`, preserving the existing router-side `data/` directory. Update the CLI too so new measurements record ON/OFF state in history. Do not replace live history with the repository's historical sample data.

## Offline regression suite

```sh
sh tests/smoke.sh
```

The tester selects ash (or BusyBox ash), with bash as a host fallback. It mocks UCI, tc, ping, iperf3, apk and QoSmate detection, isolates fixtures and outputs in a temporary directory, and cleans them on exit. The mocked apk reports `coreutils-sleep` installed; use the application's `--check` separately to verify the real package. The suite uses the selected shell's actual `sleep`, which must accept fractional seconds. No real ping or throughput traffic is generated. When a real UCI executable is available, the suite parses the template and also runs an application-level `--check` with isolated dependency mocks. Real jq is required for the smoke suite; it exits early with a diagnostic when jq is unavailable. Decimal-comma export tests run when the selected awk honors an available French or German decimal-comma locale; otherwise they report a skip.

Coverage includes configuration precedence, check-only operation, autorate enabled/disabled/unknown states, absent or malformed snapshots, rate units, debug inspection without traffic, export selections and performance permissions, configured/effective port and selected-server reporting with persistent-config preservation, bounded port and host fallback, per-endpoint sequential reports and partial-failure endpoint attribution, idle and loaded report-buffer writer failures with Autorate disabled, failure diagnostics, DNS errors, ANSI-free output, interactive clearing after successful dependency installation, failed dependency recheck and benchmark-failure clearing suppression, cron/silent suppression, rejection of partially completed sequential exports, installer migration and read-only diff.

The optional `PXS_AUTORATE_STATE_FILE` and `PXS_QOSMATE_INIT` path overrides allow isolated testing of read-only diagnostics; production defaults are unchanged.

## Live test (explicit opt-in)

After offline tests pass on OpenWrt:

```sh
PXS_CONFIG_FILE="$PWD/config/pxs_speedtestv3" ash ./pxs-speedtest-v3 -c -t 15 --no-export --no-progress
```

Throughput tests require iperf3 and jq. Confirm the endpoint permits bidirectional tests.

Multi-file result publication is not transactional; avoid simultaneous writers. A publication failure can leave CSV updated without JSONL, and may also be reported as an iperf3 endpoint failure. This pre-existing limitation is a separate follow-up. Performance JSON is replaced atomically per file with explicit UCI permissions (0644 by default, 0600 for owner-only access); aggregate CSV/JSONL permissions are separate. The default export directory is under /www and may expose diagnostics to web clients.

Development status: beta. Verify the smoke suite and actual router traffic/exports before release.
