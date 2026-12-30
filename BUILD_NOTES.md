# pXs-Speedtest v3 CLI modernization

## Scope and compatibility

This change modernizes CLI rendering, endpoint status, report lifecycle and
color controls. It keeps the iperf3 invocation, port/host candidate ordering,
stream count, measurement durations, sampling workers, QoS reads, exit codes,
UCI schema and CSV/JSONL/performance export schemas unchanged. The configured
port is retained as run state; the effective host/port are set only after a
successful measured phase. No UCI write or extra connection probe is added.

## Integration assessment

| Contract | Disposition | Consumers and evidence |
| --- | --- | --- |
| CLI arguments and exit status | KEEP | Existing `-c`, `-s`, `-t`, `-n`, ping, host, port/fallback, `--check`, `--debug`, export and progress options remain. `--no-color` is additive. `pxs-ez/ez` calls `pxs-speedtest-v3 -t 60`. |
| Spexecute benchmark invocation | KEEP | `pxs-spexecute` forwards throughput mode, duration, streams, ping targets, cron/silent options and configured port/fallback options. Its source and tests are unchanged; no migration is required. |
| Scheduled invocation | KEEP | Repository evidence includes documented cron examples in `pxs-spexecute/README.md` and a prior production-snapshot observation in `pxs-environment/BUILD_NOTES.md`. These are not a current deployed-cron or live-router audit. |
| UCI configuration | KEEP | `/etc/config/pxs_speedtestv3`, the legacy migration path, defaults and installer behavior remain unchanged. Runtime fallback does not persist the effective port. |
| Measurement/export consumers | KEEP | Spexecute and dashboard readers continue to consume the existing benchmark results and CSV, JSONL, companion and performance formats. |
| Runtime dependencies and QoS integration | KEEP | iperf3, jq, ping, optional tc/QoSmate, UCI and optional pxs-logger remain the existing integration boundaries. No dependency or service/configuration change is introduced. |

### Migration order and evidence

No caller migration is required. Install the updated executable through the
existing pXs-Speedtest v3 installer after its documented smoke gate; then
validate existing CLI callers and exported history with their normal isolated
tests. Repository evidence does not establish deployed executable parity,
current scheduled jobs, shell aliases or dynamic callers. This task performs
no production access or application deployment.

## Validation record

Local checks ran on Windows and WSL2 Ubuntu with BusyBox v1.37.0, Bash
5.3.9 and jq 1.8.1:

- `sh -n` and `bash -n` on `pxs-speedtest-v3`, `busybox ash -n` on the
  executable and smoke test, and `git diff --check` passed.
- The focused installer race fixture passed under WSL Bash: it created the
  destination directory immediately before `ln`, confirmed installation
  failed with `Cannot publish configuration without overwrite`, and verified
  no nested configuration link was created. The previous false failure was
  caused by BusyBox ash resolving its built-in `ln` ahead of the PATH mock;
  the fixture now uses the smoke harness's mock-aware interpreter and skips
  rather than falsely passing when that interpreter cannot honor PATH mocks.
- `timeout 360 bash ./tests/smoke.sh` passed all executed v3 checks, including
  endpoint-isolated sequential reports with and without export, stale-failure
  replacement, failed interactive diagnostics, cron/silent clearing
  suppression, dependency installation/recheck PTY cases, port/host fallback,
  configured/effective port and selected/last-attempt endpoint reporting,
  pre-endpoint idle failure handling, alternate upload failure without export,
  no-color, exports, measurement and installer race regressions. It verified
  successful dependency installation clears exactly once, while failed
  rechecks and benchmarks do not clear.
  The harness reported BusyBox syntax validation but used Bash for behavior
  after PATH-mock preflight.
- From `pxs-speedtest-v3/`, `bash ../pxs-spexecute/tests/v3-contract.sh`
  passed both direct v3 and
  simulated OpenWrt contract groups. The harness used Bash after its shell
  mock/AWK preflight; this is not native ash integration evidence.
- The full smoke run skipped real UCI parsing and decimal-comma locale
  coverage because they were unavailable in WSL.

### Previously completed development-router validation

This evidence is from a separate, previously authorized test-only session on
an ER605 running OpenWrt 25.12.7 on MIPS. It was not repeated for this update.
The PR executable was staged temporarily under `/tmp`; its SHA-256 matched the
working-tree executable. `--check --no-color` returned 0, and the persistent
installed executable was not replaced.

- Native `busybox ash -n` passed for the executable, smoke test and installer.
- The native ash Spexecute contract passed both direct-v3 and simulated
  OpenWrt groups. Parsing the real UCI configuration template also passed.
- The unmodified native smoke suite failed at the autorate signed-percentile
  fixture. The target BusyBox `sort -k1,1n -k2,2n` placed `-1, 19, 29, 9`
  rather than signed numeric order. Expected percentiles were
  `-1, -1, 14, 14, 29, 29`; the target returned `-1, -1, 24, 14, 9, 9`.
  A temporary smoke-suite copy skipped only that assertion and passed its
  remaining checks, including the PR regressions and PTY tests. This is not a
  pass of the unmodified suite; the MIPS signed-sort correction is separate
  from this PR.
- The decimal-comma locale case was skipped because a suitable locale was
  unavailable. PTY coverage passed after installing the test-only packages
  `diffutils`, `coreutils-timeout` and `script-utils`; those packages remain
  installed on that development router.
- The temporary staged executable was removed. No persistent application,
  UCI, service or QoS configuration was changed, and no live benchmark
  traffic was generated.

The router results are MIPS-specific and do not establish native validation
on the primary x86_64 target. No production router or network was accessed.
ER605 access was not authorized for further testing at the time. The successful
endpoint is confirmed by its measured phase, not a separate pre-measurement
probe, which would add endpoint traffic and alter benchmark timing.

### Report-buffer failure remediation follow-up

The idle and loaded report-buffer groups now stop on the first failed writer,
so the existing `backend_failed` state and `PXS_LAST_FAILURE` diagnostic cannot
be masked by the final Autorate summarizer when Autorate is disabled. The smoke
suite injects an early write failure through a temporary symlink to
`/dev/full`, verifies both report paths return failure without a connection
success status, and verifies an idle report failure prevents throughput from
starting.

Local validation ran in WSL2 Ubuntu x86_64 (Linux
6.18.58.1-microsoft-standard-WSL2, Bash 5.3.9, BusyBox 1.37.0):

- `busybox ash -n ./pxs-speedtest-v3` and
  `busybox ash -n ./tests/smoke.sh` passed.
- From `pxs-speedtest-v3/`,
  `env -i PATH=/usr/bin:/bin HOME="$HOME" TERM=xterm timeout 360 /usr/bin/bash ./tests/smoke.sh`
  passed all executed v3 checks, including both report-buffer failure
  regressions. Behavioral checks used the documented Bash fallback after the
  smoke harness's PATH-mock preflight; BusyBox ash was used for syntax checks.
- `bash ../pxs-spexecute/tests/v3-contract.sh` passed the direct-v3 and
  simulated OpenWrt contract groups using its Bash fallback.
- `git -c core.safecrlf=false diff --check` passed.
- Real UCI coverage was extended to run application-level `--check`
  reads against the repository template while dependency commands remained
  isolated mocks. The test verifies baseline, port and ping values.
- Real UCI parsing and decimal-comma locale coverage were skipped because
  neither was available in WSL. No native router testing or SSH was performed.

An initial report-buffer fixture run returned success because its injected
paths were not exported; the fixture was corrected and the complete
clean-environment smoke run passed. A diagnostic `bash -x` run stopped at the
existing host-normalization comparison, whose isolated byte-for-byte fixture
passed. One inherited-environment smoke run also stopped at the final marker
guard (`-e: command not found`); the complete clean-environment run above passed
the marker guard and all remaining installer and logger checks. The previously
documented native MIPS signed-sort failure remains separate and unresolved.

### Autorate stale-state remediation

Speedtest now uses one complete-snapshot reader for both the runtime panel and
phase observation collector. It rejects state older than five seconds or more
than one second ahead of `/proc/uptime`; stale state is shown as unavailable
and is not added to measurement observations. The smoke suite covers stale
runtime display and sampler rejection, including a direct BusyBox ash sampler
case. Its synthetic Autorate fixture refreshes `state_uptime` during the
15-second baseline scenario to model the daemon continuing to publish state.

Local validation ran in WSL2 Ubuntu x86_64 (Linux
6.18.58.1-microsoft-standard-WSL2, Bash 5.3.9, BusyBox 1.37.0, jq 1.8.1):

- From `pxs-speedtest-v3/`, `busybox ash -n ./pxs-speedtest-v3` and
  `busybox ash -n ./tests/smoke.sh` passed.
- `env -i PATH=/usr/bin:/bin HOME="$HOME" TERM=xterm timeout 360 /usr/bin/bash ./tests/smoke.sh`
  passed all executed checks, including the stale display/sample regressions,
  report-buffer regressions, and the long automatic-baseline observation
  check. The behavioral suite used its documented Bash fallback because
  BusyBox ash did not resolve the PATH mocks; the stale sampler also passed
  directly under WSL BusyBox ash.
- `bash ../pxs-spexecute/tests/v3-contract.sh` passed both direct-v3 and
  simulated OpenWrt groups using its Bash fallback.
- `git -c core.safecrlf=false diff --check -- pxs-speedtest-v3/pxs-speedtest-v3 pxs-speedtest-v3/tests/smoke.sh pxs-speedtest-v3/README.md pxs-speedtest-v3/BUILD_NOTES.md`
  passed.
- `shellcheck -s sh ./pxs-speedtest-v3 ./tests/smoke.sh` returned warnings
  (including SC3040/SC3043 for the project's BusyBox-targeted `pipefail` and
  `local` constructs, plus existing smoke-test warnings); it is not recorded
  as a clean pass.
- Real UCI parsing was unavailable. Decimal-comma locale coverage was skipped
  because `fr_FR.UTF-8` is not installed. No native OpenWrt or router testing
  was performed; target validation remains outstanding.

### iperf3 retry policy remediation

Only an explicit connection refusal or iperf3's `ACCESS_DENIED` busy diagnostic
can advance to another endpoint. A refusal must be reported by `IECONNECT`;
a bare refusal or the same errno in `IERECVMESSAGE` is terminal. Recognized DNS
and routing diagnostics override retryable diagnostics. A reset, peer close or
`Socket not connected` is terminal: the diagnostic alone cannot establish
that throughput had not started. Candidate
ordering, per-endpoint report and export staging, and publication gates are
unchanged. After a terminal upload failure, the CLI can display the completed
download, but it does not publish any phase, including the idle baseline.
Per-attempt diagnostic retention is a separate follow-up.

The smoke fixtures check that retries use the next eligible endpoint and that
terminal errors stop even with port and host fallback enabled. They also check
that a reset after a completed download only displays that download and publishes
neither history, performance sidecars nor companion output. Successful sequential
fallback must contain only the alternate endpoint's loaded results in the
report and CSV/JSONL/companion output.

On WSL2 Ubuntu 26.04.1 x86_64, `sh -n`, `bash -n`, `busybox ash -n`, and
`sh ./install.sh --check` passed. The full smoke suite passed with
`env -i PATH=/usr/bin:/bin HOME=$HOME TERM=xterm timeout 360 /usr/bin/bash ./tests/smoke.sh`.
Both Spexecute contract groups passed with
`env -i PATH=/usr/bin:/bin HOME=$HOME TERM=xterm /usr/bin/bash ../pxs-spexecute/tests/v3-contract.sh`.
Both suites used their Bash fallback for mocked behavior; an isolated
classifier fixture also ran directly under WSL BusyBox ash. Real UCI and
decimal-comma locale coverage were skipped.

For this follow-up, Windows interface and route inspection found two active
physical gateway paths. ER605 management identity, isolation from production
management, and a safe lab WAN path could not be established. No SSH or live
router traffic was attempted. The deployed iperf3 version and two consecutive
successful runs in each Autorate state remain to be verified.

### DNS diagnostic and review follow-up

The regression suite includes the independent review's verbatim iperf3 3.20
name-resolution failure ending in `Resource temporarily unavailable`, both
before any throughput result and after an idle baseline and download have
been staged. Both cases must stop without trying another port or host; the
latter must not publish the staged history, performance files or companion
output. The existing text-based classifier is unchanged. An errno-derived
DNS error indistinguishable from an `IECONNECT` refusal remains a potential
ambiguity; behavior on OpenWrt musl has not been established.

The maintainer chose the conservative retry policy despite the availability
tradeoff. A JSON measurement-marker strategy needs separate investigation
against the deployed iperf3 and is not part of this PR.

The base revision `5eec254e5b0ee61084220b53ebea1edd5f40d200`
already appends CSV before JSONL and reports an endpoint failure when
publication fails. Partial multi-file publication and the misleading diagnostic
remain unfixed follow-up work; no export schemas or publication behavior change.
The same base already sets `AUTO_BASELINE=1`, `BASELINE_DURATION=15` and
activates the baseline for throughput when `TESTIDLE=0`; Spexecute's unchanged
`run_speedtest_phase` passes no `--no-idle`. These defaults and caller behavior
were not introduced by this PR. Existing schedule timing still warrants
deployment-specific assessment; no deployed cron state was inspected.

Validation for this follow-up used WSL2 Ubuntu 26.04.1 x86_64, Linux
6.18.58.1, Bash 5.3.9, BusyBox 1.37.0, jq 1.8.1, ShellCheck 0.11.0,
iperf3 3.20 and glibc 2.43:

- `sh -n`, `bash -n` and `busybox ash -n` passed for the v3 executable,
  smoke suite, installer and Spexecute v3 contract script.
- From `pxs-speedtest-v3/`,
  `env -i PATH=/usr/bin:/bin HOME="$HOME" TERM=xterm timeout 360 /usr/bin/bash ./tests/smoke.sh`
  exited 0 with all executed checks passed. It covered both new DNS cases,
  retry and terminal classifications, sequential staging, fallback and
  CSV/JSONL/companion/performance exports. The mock preflight selected Bash
  for behavior; real UCI and decimal-comma locale checks were skipped.
- From the same directory,
  `env -i PATH=/usr/bin:/bin HOME="$HOME" TERM=xterm timeout 180 /usr/bin/bash ../pxs-spexecute/tests/v3-contract.sh`
  passed both direct-v3 and simulated OpenWrt groups using Bash fallback.
- A real iperf3 3.20 connection to a bound, non-listening loopback port
  returned the `IECONNECT` refusal diagnostic. The unchanged classifier
  returned retry for that actual output and terminal for the review's DNS
  fixture under WSL `sh`, Bash and BusyBox ash. No actual DNS failure was
  generated in this follow-up.
- `sh pxs-speedtest-v3/install.sh --check` and
  `git -c core.safecrlf=false diff --check` passed, as did the diff check
  against the PR base.
- `shellcheck -s sh` was not clean. Against the PR base, the executable has
  the same warning codes with four additional SC3043 instances (69 versus 65);
  the smoke suite has SC1007 twice, SC2016 once and SC3043 three times
  versus none at base. Comparing this follow-up's smoke suite to its prior
  HEAD showed identical code/message counts; no executable changed here.

No router, production infrastructure or live external speedtest was accessed.
The installed iperf3 uses glibc; neither musl-gcc nor a musl loader was found.
Musl DNS errno behavior and native OpenWrt validation remain unverified.
The earlier native MIPS signed-sort failure and x86_64 acceptance requirements
remain outstanding.

### Real UCI and decimal-comma validation closure

The local WSL2 Ubuntu 26.04.1 environment now has real OpenWrt UCI built
temporarily from the OpenWrt libubox and UCI sources. The smoke suite parses
the repository UCI template and, when a real `uci` executable is available,
runs the application in `--check --no-color` mode with isolated dependency
mocks. It asserts the real template's baseline, port and ping values; no
measurement or network traffic is started.

French and German locale sources were generated locally. The default GNU awk
does not produce decimal commas in this image, but `mawk` does. A full smoke
run with `awk` mapped to mawk and real UCI in `/usr/local/bin` passed the
existing decimal-comma idle-only and concurrent export checks for CSV, JSONL,
throughput and performance sidecars.

Executed validation for the follow-up:

- Syntax: `sh -n`, `bash -n` and `busybox ash -n` passed.
- `sh pxs-speedtest-v3/install.sh --check` passed.
- `git -c core.safecrlf=false diff --check` passed.
- Full smoke with real UCI and mawk:
  `env -i PATH=/tmp/pr119-awk-bin:/usr/local/bin:/usr/bin:/bin HOME="$HOME" TERM=xterm timeout 360 /usr/bin/bash ./tests/smoke.sh`
  exited 0.
- `pxs-spexecute/tests/v3-contract.sh` passed both direct-v3 and simulated
  OpenWrt contract groups using its Bash fallback.

No router or production infrastructure was accessed. No live benchmark was
started. The retry classifier and publication behavior were not changed.

## Interactive completion follow-up to #119

The original x86_64 run used OpenWrt 25.12.7, iperf3 3.22, four streams per direction and static HFSC shaping. It reported 861.72/21.35 Mbps on port 5208. The successful concurrent report in a fresh session required considerable scrolling. A separate idle-only run displayed duplicate headings even though its trace contained one final-report call. The terminal-specific cause remains unconfirmed.

The compact view reuses measured rates and the existing ping parser. Its loaded rows and rates reset with the detailed report on each endpoint attempt. CPU percentages come from the existing phase overhead lines. The summary is formatted before clearing. The detailed view uses the original report buffers and pages only on explicit selection. Pager input uses descriptor 3 so reading commands cannot consume report lines. No new package, configuration key, export field or persistent report file is required.

The offline suite exercises menu choices and fixture values. Real terminal verification remains necessary for screen clearing, scrollback, paging and narrow windows. Compare idle-only, simultaneous and sequential runs with direct verbose output. Confirm that failed attempts preserve diagnostics and that unattended callers never wait for input. The earlier device evidence applies to #119 only.

### Terminal refinement

At 0f83ed2 the maintainer verified the offline fixture in WSL and the interactive idle-only transition on OpenWrt x86_64. The compact view showed 08:15:06 and the detailed view showed 08:15:42 for the same run. Capture the display time before the menu, pass the title mode through the pager, and keep the original heading and version field for unattended output and errors. The compact table now selects phase statistics when no comparison is available. These presentation changes need a fresh native check.
