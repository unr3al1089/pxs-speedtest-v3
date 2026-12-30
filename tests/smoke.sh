#!/bin/sh
# Offline regression suite for the standalone v3. No live network traffic.
set -eu
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
SCRIPT="$ROOT/pxs-speedtest-v3"
tmp=$(mktemp -d /tmp/pxs-v3-smoke.XXXXXX)
state_refresh_pid=''
cleanup() {
    if [ -n "$state_refresh_pid" ]; then
        kill "$state_refresh_pid" 2>/dev/null || :
        wait "$state_refresh_pid" 2>/dev/null || :
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
refresh_state_uptime() {
    local state_file="${1:-${PXS_AUTORATE_STATE_FILE:-}}"
    local state_uptime
    [ "${MOCK_KEEP_STATE_UPTIME:-0}" = 0 ] || return 0
    [ -n "$state_file" ] && [ -f "$state_file" ] || return 0
    grep -q '^state_uptime=' "$state_file" || return 0
    state_uptime=$(awk 'NR == 1 { printf "%d", int($1); exit }' /proc/uptime) || return 1
    sed "s/^state_uptime=.*/state_uptime=$state_uptime/" "$state_file" >"$state_file.refresh" || return 1
    mv "$state_file.refresh" "$state_file"
}
if command -v ash >/dev/null 2>&1; then
    shell=ash
elif command -v busybox >/dev/null 2>&1 && busybox ash -c ':' >/dev/null 2>&1; then
    shell=busybox
elif command -v bash >/dev/null 2>&1; then
    shell=bash
    echo 'NOTE: bash fallback; repeat on OpenWrt ash before release'
else
    echo 'FAIL: ash or bash required' >&2
    exit 1
fi
invoke() {
    if [ "${1:-}" = "$SCRIPT" ]; then
        refresh_state_uptime || fail 'could not refresh the Autorate state fixture'
    fi
    if [ "$shell" = busybox ]; then busybox ash "$@" </dev/null; else "$shell" "$@" </dev/null; fi
}
fail() { printf 'FAIL: %s\n' "$*" >&2; [ ! -f "$tmp/output" ] || cat "$tmp/output" >&2; exit 1; }
assert_text() { grep -Eq "$1" "$tmp/output" || fail "missing output: $1"; }
reject_text() { if grep -Eq "$1" "$tmp/output"; then fail "unexpected output: $1"; fi; }
pass() { printf 'PASS: %s\n' "$*"; }
invoke -n "$SCRIPT"
pass "syntax ($shell)"
command -v jq >/dev/null 2>&1 || { echo 'FAIL: jq is required for the v3 smoke suite' >&2; exit 1; }
# Check the prerequisite diagnostic with a private PATH that contains no jq.
mkdir "$tmp/no-jq-bin"
for tool in dirname mktemp rm ash busybox bash; do
    tool_path=$(command -v "$tool" 2>/dev/null) || continue
    case "$tool_path" in /*) ln -s "$tool_path" "$tmp/no-jq-bin/$tool" ;; esac
done
actual=0
PATH="$tmp/no-jq-bin" invoke "$ROOT/tests/smoke.sh" >"$tmp/no-jq-output" 2>&1 || actual=$?
[ "$actual" -eq 1 ] || fail 'missing jq did not fail the smoke suite'
grep -Fq 'FAIL: jq is required for the v3 smoke suite' "$tmp/no-jq-output" || fail 'missing jq diagnostic'
pass 'missing jq fails early with a clear diagnostic'
REAL_UCI_PATH=$(command -v uci 2>/dev/null || :)
if [ -n "$REAL_UCI_PATH" ]; then
    uci -c "$ROOT/config" show pxs_speedtestv3 >/dev/null || fail 'real UCI template parse'
    pass 'real UCI template parse'
else
    echo 'SKIP: real UCI unavailable'
fi
mkdir "$tmp/bin"
cat >"$tmp/bin/uci" <<'MOCK'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in
        -c) shift 2 ;;
        -q) shift ;;
        show) [ "${MOCK_BAD_UCI:-0}" = 0 ]; exit $? ;;
        get)
            case "$2" in
                config.general.test_speed) echo 2 ;;
                config.general.test_idle) echo "${MOCK_TEST_IDLE:-0}" ;;
                config.general.idle_duration) echo 7 ;;
                config.general.auto_baseline) [ -n "${MOCK_BASELINE:-}" ] || exit 1; echo "$MOCK_BASELINE" ;;
                config.general.baseline_duration) [ -n "${MOCK_BASELINE_DURATION:-}" ] || exit 1; echo "$MOCK_BASELINE_DURATION" ;;
                config.general.speed_duration) echo 60 ;;
                config.general.iperf_port) echo "${MOCK_PORT:-5201}" ;;
                config.general.iperf_fallback_range) echo "${MOCK_RANGE:-5201-5210}" ;;
                config.general.iperf_host_fallback_enabled) [ -n "${MOCK_HOST_ENABLED:-}" ] || exit 1; echo "$MOCK_HOST_ENABLED" ;;
                config.general.iperf_fallback_hosts) [ "${MOCK_HOSTS+x}" = x ] || exit 1; echo "$MOCK_HOSTS" ;;
                config.export.enabled)
                    [ "${MOCK_EXPORT:-0}" != missing ] || exit 1
                    echo "${MOCK_EXPORT:-0}" ;;
                config.export.performance_mode) echo "${MOCK_MODE:-0644}" ;;
                qosmate.global.enabled) echo 1 ;;
                qosmate.settings.ROOT_QDISC) echo hfsc ;;
                qosmate.settings.DOWNRATE) echo 900000 ;;
                qosmate.settings.UPRATE) echo 40000 ;;
                qosmate.hfsc.gameqdisc) echo fq_codel ;;
                qosmate.hfsc.nongameqdisc) echo cake ;;
                qosmate.advanced.WASHDSCPUP|qosmate.advanced.WASHDSCPDOWN) echo 1 ;;
                qosmate.autorate.enabled)
                    [ "${MOCK_AUTORATE:-1}" != unknown ] || exit 1
                    echo "${MOCK_AUTORATE:-1}" ;;
                qosmate.autorate.reflectors) echo '8.8.8.8 8.8.4.4' ;;
                qosmate.autorate.flash_history) echo 1 ;;
                qosmate.autorate.log_changes) echo 0 ;;
                qosmate.autorate.interval) echo 250 ;;
                qosmate.autorate.min_ul_rate) echo 25043 ;;
                qosmate.autorate.min_dl_rate) echo 250000 ;;
                qosmate.autorate.latency_increase_threshold) echo 5 ;;
                qosmate.autorate.latency_decrease_threshold) echo 15 ;;
                qosmate.autorate.refractory_increase) echo 2 ;;
                qosmate.autorate.refractory_decrease) echo 1 ;;
                qosmate.autorate.adjust_up_factor) echo 102 ;;
                qosmate.autorate.adjust_down_factor) echo 85 ;;
                network.wan.device) echo eth1 ;;
                *) exit 1 ;;
            esac
            exit 0 ;;
        *) exit 1 ;;
    esac
done
exit 1
MOCK
cat >"$tmp/bin/tc" <<'MOCK'
#!/bin/sh
[ "${MOCK_TC_MISSING:-0}" = 0 ] || exit 1
case "$1" in
    -V) echo 'tc mock' ;;
    qdisc) echo 'qdisc hfsc 1: root refcnt 2' ;;
    *) exit 1 ;;
esac
MOCK
cat >"$tmp/bin/ping" <<'MOCK'
#!/bin/sh
echo ping >>"$PING_MARKER"
if [ "${MOCK_REQUIRE_C_LOCALE:-0}" = 1 ]; then
    printf '%s\n' "${LC_ALL:-unset}" >>"$PING_LOCALE_MARKER"
    [ "${LC_ALL:-}" = C ] || { printf 'localized ping output\n'; exit 0; }
fi
if [ "${MOCK_NO_PING:-0}" = 1 ]; then
    printf '1 packets transmitted, 0 packets received, 100%% packet loss\n'
    exit 1
fi
printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n'
if [ "${MOCK_PING_FORMAT:-}" = iputils ]; then
    printf '4 packets transmitted, 3 received, 25%% packet loss, time 3000ms\n'
else
    printf '1 packets transmitted, 1 packets received, 0%% packet loss\n'
fi
MOCK
cat >"$tmp/bin/iperf3" <<'MOCK'
#!/bin/sh
port='' host='' direction=upload
while [ "$#" -gt 0 ]; do
    case "$1" in
        -p) port="$2"; shift 2 ;;
        -c) host="$2"; shift 2 ;;
        -R) direction=download; shift ;;
        --bidir) direction=concurrent; shift ;;
        *) shift ;;
    esac
done
printf '%s %s\n' "$port" "$direction" >>"$IPERF_MARKER"
printf '%s %s %s\n' "$host" "$port" "$direction" >>"$HOST_MARKER"
case "${MOCK_IPERF:-ok}:$host:$direction" in
    host-busy:speedtest.nyc1.us.leaseweb.net:*|\
    host-sequential:speedtest.nyc1.us.leaseweb.net:upload|\
    host-alternate-upload-busy:speedtest.nyc1.us.leaseweb.net:upload|\
    host-alternate-upload-busy:speedtest.alternate.test:upload|\
    all-busy:*:*)
        printf '{"error":"server is busy running a test"}\n'; exit 1 ;;
esac
case "${MOCK_IPERF:-ok}:$port:$direction" in
    busy:5201:*)
        printf '{"error":"the server is busy running a test. try again later"}\n'; exit 1 ;;
    refused:5201:*)
        printf '{"error":"unable to connect to server - server may have stopped running or use a different port, firewall issue, etc.: Connection refused"}\n'
        exit 1 ;;
    control-refused:*:*)
        printf '{"error":"unable to receive control message - port may not be available, the other side may have stopped running, etc.: Connection refused"}\n'
        exit 1 ;;
    bare-refused:*:*) printf '%s\n' 'Connection refused' >&2; exit 1 ;;
    dns:*:*)
        printf '%s\n' 'iperf3: error - unable to connect to server: Connection refused' >&2
        printf '{"error":"name or service not known"}\n'; exit 1 ;;
    dns-errno:*:*|dns-errno-upload:*:upload)
        printf '%s\n' '{"error":"unable to connect to server - server may have stopped running or use a different port, firewall issue, etc.: Resource temporarily unavailable"}'
        exit 1 ;;
    network:*:*)
        printf '%s\n' 'iperf3: error - the server is busy running a test. try again later' >&2
        printf '{"error":"Network is unreachable"}\n'; exit 1 ;;
    closed:*:*) printf '{"error":"unable to receive control message: Connection closed by peer"}\n'; exit 1 ;;
    control-closed:*:*)
        printf '%s\n' 'iperf3: error - the server is busy running a test. try again later' >&2
        printf '{"error":"control socket has closed unexpectedly"}\n'; exit 1 ;;
    disconnected:*:*)
        printf '{"error":"unable to receive control message - port may not be available, the other side may have stopped running, etc.: Socket not connected"}\n'
        exit 1 ;;
    generic-busy:*:*) printf '{"error":"server is busy"}\n'; exit 1 ;;
    sequential-failure:*:upload)
        printf '{"intervals":[{"sum":{"bytes":1024}}],"error":"unable to receive control message: Connection reset by peer"}\n'
        exit 1 ;;
esac
if [ "${MOCK_IPERF:-ok}" = ports-busy ]; then
    case " ${MOCK_BUSY_PORTS:-} " in
        *" $port "*)
            printf '{"error":"server is busy running a test"}\n'
            exit 1
            ;;
    esac
fi
sleep "${MOCK_IPERF_DELAY:-0}"
download_bps=25000000
case "${MOCK_IPERF:-ok}:$host:$direction" in
    host-sequential:speedtest.nyc1.us.leaseweb.net:download|\
    host-alternate-upload-busy:speedtest.nyc1.us.leaseweb.net:download) download_bps=100000000 ;;
    host-sequential:speedtest.nocix.net:download|\
    host-alternate-upload-busy:speedtest.alternate.test:download) download_bps=200000000 ;;
esac
printf '{"end":{"sum_received":{"bits_per_second":%s},"sum_received_bidir_reverse":{"bits_per_second":750000000}}}\n' "$download_bps"
MOCK
cat >"$tmp/bin/apk" <<'MOCK'
#!/bin/sh
if [ "$#" -eq 3 ] && [ "$1" = info ] && [ "$2" = -e ] && [ "$3" = coreutils-sleep ]; then
    printf '%s\n' "$*" >>"$APK_QUERY_MARKER"
    exit 0
fi
echo apk >>"$APK_MARKER"
exit 1
MOCK
cat >"$tmp/bin/pxs-autospeed" <<'MOCK'
#!/bin/sh
echo auto >>"$AUTO_MARKER"
exit 1
MOCK
# Presence-only mock; the application must never invoke the QoSmate service.
cat >"$tmp/qosmate" <<'MOCK'
#!/bin/sh
echo service >>"$SERVICE_MARKER"
exit 1
MOCK
cat >"$tmp/bin/pxs-logger" <<'MOCK'
#!/bin/sh
[ "$1" = log ] && [ "$#" -eq 3 ] || exit 9
printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$2" "$3" "$LOG_WARNINGS" "$LOG_ERRORS" "$LOG_CRITICAL" "$LOG_NOTICE" "$LOG_INFO" "$ENABLE_COLOR" >>"$LOGGER_MARKER"
# Simulate noisy output and a failed sink without affecting the measurement.
printf 'LOGGER STDOUT\n'
printf 'LOGGER STDERR\n' >&2
exit "${MOCK_LOGGER_STATUS:-0}"
MOCK
cat >"$tmp/bin/clear" <<'MOCK'
#!/bin/sh
printf 'clear\n' >>"$CLEAR_MARKER"
printf '\033[H\033[2J'
MOCK
chmod +x "$tmp/bin/"* "$tmp/qosmate"
printf '%s\n' "config speedtest 'general'" "    option iperf_port '5201'" >"$tmp/config"
cat >"$tmp/state" <<'STATE'
ul_rate=40043
dl_rate=903115
achieved_ul=34
achieved_dl=1000
latency=123
baseline=113
ul_load_pct=0
dl_load_pct=0
state_uptime=0
STATE
refresh_state_uptime "$tmp/state" || fail 'could not initialize the Autorate state fixture'
PXS_TEST_HOST_PATH=$PATH
PATH="$tmp/bin:$PXS_TEST_HOST_PATH"
# Refuse to run a real network client or logger if ash prefers built-in applets.
mock_paths_ok() {
    # The command string is intentionally expanded by the child shell, not this shell.
    # shellcheck disable=SC2016
    invoke -c '
        for tool in uci ping iperf3 tc apk pxs-autospeed pxs-logger clear; do
            [ "$(command -v "$tool")" = "$1/$tool" ] || exit 1
        done
    ' smoke "$tmp/bin"
}
if ! mock_paths_ok; then
    command -v bash >/dev/null 2>&1 || fail 'shell bypasses mocks and Bash is unavailable'
    shell=bash
    echo 'NOTE: Bash fallback because the selected shell bypasses PATH mocks'
    mock_paths_ok || fail 'unsafe smoke command resolution'
fi
PXS_CONFIG_FILE="$tmp/config"
PXS_QOSMATE_INIT="$tmp/qosmate"
PXS_AUTORATE_STATE_FILE="$tmp/state"
PXS_RESULTS_DIR="$tmp/default-results"
PXS_SPEEDPING_PHASE_FILE=''
NO_COLOR=1
PING_MARKER="$tmp/ping-called" IPERF_MARKER="$tmp/iperf-called" APK_MARKER="$tmp/apk-called"
PING_LOCALE_MARKER="$tmp/ping-locale"
APK_QUERY_MARKER="$tmp/apk-query-called"
AUTO_MARKER="$tmp/auto-called" SERVICE_MARKER="$tmp/service-called"
export PATH PXS_CONFIG_FILE PXS_QOSMATE_INIT PXS_AUTORATE_STATE_FILE PXS_RESULTS_DIR PXS_SPEEDPING_PHASE_FILE NO_COLOR
LOGGER_MARKER="$tmp/logger-called"
HOST_MARKER="$tmp/host-called"
CLEAR_MARKER="$tmp/clear-called"
export HOST_MARKER MOCK_HOST_ENABLED MOCK_HOSTS CLEAR_MARKER MOCK_BUSY_PORTS MOCK_PORT MOCK_RANGE
export PING_MARKER PING_LOCALE_MARKER IPERF_MARKER APK_MARKER APK_QUERY_MARKER AUTO_MARKER SERVICE_MARKER LOGGER_MARKER
export MOCK_LOGGER_STATUS
# If a real UCI executable was found, exercise application-level reads with
# isolated dependency mocks rather than stopping at a template-only parse.
if [ -n "${REAL_UCI_PATH:-}" ]; then
    mkdir "$tmp/real-uci-check-bin"
    ln -s "$REAL_UCI_PATH" "$tmp/real-uci-check-bin/uci"
    for tool in ping iperf3 tc apk pxs-logger clear; do
        ln -s "$tmp/bin/$tool" "$tmp/real-uci-check-bin/$tool"
    done
    actual=0
    PATH="$tmp/real-uci-check-bin:$PXS_TEST_HOST_PATH" \
        PXS_CONFIG_FILE="$ROOT/config/pxs_speedtestv3" NO_COLOR=1 \
        invoke "$SCRIPT" --check --no-color >"$tmp/output" 2>&1 || actual=$?
    [ "$actual" -eq 0 ] || fail "real UCI application --check returned $actual"
    assert_text 'Idle Latency Test[[:space:]]*: Enabled'
    assert_text 'Idle Duration[[:space:]]*: 15 second\(s\)'
    assert_text 'Configured Port[[:space:]]*: 5201'
    assert_text 'Ping Target 1[[:space:]]*: 8\.8\.8\.8'
    assert_text 'Configuration and dependency checks passed; no test executed'
    pass 'real UCI application configuration and --check reads'
fi
# Make default assertions independent of the invoking environment.
unset LOG_WARNINGS LOG_ERRORS LOG_CRITICAL LOG_NOTICE LOG_INFO PXS_EXPORT
unset MOCK_PING_FORMAT MOCK_TEST_IDLE MOCK_BASELINE_DURATION
export MOCK_AUTORATE MOCK_BAD_UCI MOCK_TC_MISSING MOCK_IPERF MOCK_MODE MOCK_PING_FORMAT
export MOCK_TEST_IDLE MOCK_BASELINE_DURATION
run() { invoke "$SCRIPT" "$@" >"$tmp/output" 2>&1 || fail "command failed: $*"; }
run_with_state_refresh() {
    (
        while :; do
            sleep 1
            refresh_state_uptime "$tmp/state" || exit 1
        done
    ) &
    state_refresh_pid=$!
    run "$@"
    local status=$?
    kill "$state_refresh_pid" 2>/dev/null || :
    wait "$state_refresh_pid" 2>/dev/null || :
    state_refresh_pid=''
    return "$status"
}
expect_status() {
    expected="$1"; shift
    actual=0
    invoke "$SCRIPT" "$@" >"$tmp/output" 2>&1 || actual=$?
    [ "$actual" -eq "$expected" ] || fail "expected exit $expected, got $actual: $*"
}
esc=$(printf '\033')
# Exercise the actual diagnostic-to-logger boundary, not a duplicate sanitizer.
# The mock records raw arguments with %s; pxs-logger renders its message with %b.
: >"$LOGGER_MARKER"
bad_arg=$(printf '%s\r\n%s\t%s\001\177%s' '--bad\name' 'line\c' 'tab' 'end')
expect_status 2 "$bad_arg"
printf '%s\n' 'error|[pXs-Speedtest-v3] Unrecognized argument: --bad\\name  line\\c tabend|0|1|1|0|0|0' >"$tmp/logger-expected"
cmp -s "$tmp/logger-expected" "$LOGGER_MARKER" || fail 'logger sanitizer changed literal backslashes or allowed control characters/multiline records'
reject_text 'LOGGER STDOUT|LOGGER STDERR'
rm -f "$LOGGER_MARKER"
pass 'logger sanitizer: backslashes, CR/LF, tab, SOH and DEL'
expect_status 2 --no-color --iperf-port 65536
assert_text 'iperf3 port must be between 1 and 65535'
if grep -F "$esc" "$tmp/output" >/dev/null; then fail '--no-color error emitted ANSI'; fi
rm -f "$LOGGER_MARKER"

# Read the standalone script's declaration without executing its startup code.
expected_version=$(sed -n 's/^PXS_SPEEDTEST_VERSION="\([^"]*\)"$/\1/p' "$SCRIPT")
printf '%s\n' "$expected_version" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' ||
    fail 'missing or invalid PXS_SPEEDTEST_VERSION'
run --version
printf 'pXs-Speedtest %s\n' "$expected_version" >"$tmp/expected-version"
cmp -s "$tmp/expected-version" "$tmp/output" ||
    fail "expected --version to print pXs-Speedtest $expected_version"
run --help --no-color
assert_text 'Defaults config.*config'
assert_text 'no-color'
if grep -F "$esc" "$tmp/output" >/dev/null; then fail '--no-color help emitted ANSI'; fi
# Exercise the full OpenWrt dependency path even when the host is not OpenWrt.
sed 's|\[ -f /etc/openwrt_release \]|return 0|' "$SCRIPT" >"$tmp/openwrt-script"
rm -f "$APK_QUERY_MARKER"
invoke "$tmp/openwrt-script" --check -c --export-dir "$tmp/check-results" >"$tmp/output" 2>&1 ||
    fail 'simulated OpenWrt check failed'
assert_text '\[COREUTILS-SLEEP\].*Installed \(fractional sleep available\)'
grep -Fxq 'info -e coreutils-sleep' "$APK_QUERY_MARKER" || fail 'OpenWrt check did not query mocked apk'
[ ! -e "$APK_MARKER" ] || fail 'OpenWrt check attempted a package operation'
pass 'full OpenWrt check uses mocked read-only package query'
run --check -c --export --export-dir "$tmp/check-results"
assert_text 'QoS Autorate Configuration'
assert_text 'QoS Autorate Runtime'
assert_text 'Upload Rate[[:space:]]*: 40 Mbps'
assert_text 'Download Rate[[:space:]]*: 903 Mbps'
assert_text 'Achieved Upload[[:space:]]*: 34 Kbps'
assert_text 'Achieved Download[[:space:]]*: 1 Mbps'
assert_text 'Current Latency[[:space:]]*: 12 ms'
assert_text 'Baseline Latency[[:space:]]*: 11 ms'
assert_text 'State Uptime[[:space:]]*: [0-9]+ hour\(s\) [0-9]+ minute\(s\) [0-9]+ second\(s\)'
assert_text 'Persistent History[[:space:]]*: Enabled'
assert_text 'Test Duration[[:space:]]*: 60 second\(s\)'
assert_text '\[ Export Configuration \]'
assert_text 'Exporting[[:space:]]*: Enabled'
assert_text 'Export Location[[:space:]]*: .*check-results'
assert_text 'Export CSV[[:space:]]*: Enabled'
assert_text 'Export JSONL[[:space:]]*: Enabled'
assert_text 'Perf\. Exporting[[:space:]]*: Enabled'
assert_text 'no test executed'
[ ! -e "$LOGGER_MARKER" ] || fail 'help, version or check wrote a log'
[ ! -e "$tmp/check-results" ] && [ ! -e "$PING_MARKER" ] && [ ! -e "$IPERF_MARKER" ] || fail 'check-only side effects'
MOCK_EXPORT=missing run --check -c --export-dir "$tmp/default-export" --export-format csv
reject_text '\[ Export Configuration \]|Exporting[[:space:]]*: Enabled'
MOCK_EXPORT=1 run --check -c
assert_text 'Exporting[[:space:]]*: Enabled'
MOCK_EXPORT=1 run --check -c --no-export
reject_text '\[ Export Configuration \]|Exporting[[:space:]]*: Enabled'
run --check -c --export --no-export
reject_text '\[ Export Configuration \]|Exporting[[:space:]]*: Enabled'
run --check -c --no-export --export
assert_text 'Exporting[[:space:]]*: Enabled'
run --check -c 3 --no-export
assert_text 'Test Duration[[:space:]]*: 3 second\(s\)'
assert_text 'Idle Duration[[:space:]]*: 15 second\(s\)'
run --check -t 3 --no-export
assert_text 'Idle Duration[[:space:]]*: 15 second\(s\)'
assert_text 'Test Duration[[:space:]]*: 3 second\(s\)'
MOCK_BASELINE_DURATION=8 run --check -t 3 --no-export
assert_text 'Idle Duration[[:space:]]*: 8 second\(s\)'
MOCK_TEST_IDLE=1 run --check -t 3 --no-export
assert_text 'Idle Duration[[:space:]]*: 7 second\(s\)'
run --check -i 2 -t 3 --no-export
assert_text 'Idle Duration[[:space:]]*: 2 second\(s\)'
run --check --no-idle --no-export
assert_text 'Idle Latency Test[[:space:]]*: Disabled'
MOCK_BASELINE=0 run --check --no-export
assert_text 'Idle Latency Test[[:space:]]*: Disabled'
run --check --idle-only -t 3 --no-export
assert_text 'Mode[[:space:]]*: Idle Latency Only'
assert_text 'Idle Duration[[:space:]]*: 3 second\(s\)'
run --check --idle-only 3 --no-export
assert_text 'Mode[[:space:]]*: Idle Latency Only'
assert_text 'QoS Autorate Runtime'
reject_text '\[ QoS (Configuration|Autorate Configuration) \]'
reject_text 'Export Configuration|Exporting|Export Location|Export CSV|Export JSONL'
export MOCK_EXPORT=0
run --check --idle-only
reject_text 'Export Configuration|Exporting|Export Location|Export CSV|Export JSONL'
run --check --idle-only --export
assert_text '\[ Export Configuration \]'
assert_text 'Exporting[[:space:]]*: Enabled'
unset MOCK_EXPORT
pass 'check-only, QoSmate runtime, rate units and UCI/CLI precedence'
MOCK_AUTORATE=0
run --check -c
assert_text 'Autorate[[:space:]]*: Disabled'
reject_text 'QoS Autorate Configuration|QoS Autorate Runtime'
assert_text 'no test executed'
MOCK_AUTORATE=unknown
run --check -c
assert_text 'Autorate[[:space:]]*: Unknown'
reject_text 'QoS Autorate Runtime'
MOCK_AUTORATE=1
mv "$tmp/state" "$tmp/state.good"
run --check --idle-only
assert_text 'Runtime Status.*Unavailable'
assert_text 'no test executed'
printf 'ul_rate=bad\n' >"$tmp/state"
run --check --idle-only
assert_text 'Runtime Status.*Unavailable'
reject_text 'integer expression|Illegal number|arithmetic syntax|bad number'
mv "$tmp/state.good" "$tmp/state"
current_uptime=$(awk 'NR == 1 { printf "%d", int($1); exit }' /proc/uptime)
[ "$current_uptime" -gt 6 ] || fail 'system uptime too short for stale-state regression'
sed 's/^state_uptime=.*/state_uptime=1/' "$tmp/state" >"$tmp/stale-state" || fail 'could not create stale Autorate state'
PXS_AUTORATE_STATE_FILE="$tmp/stale-state"
export PXS_AUTORATE_STATE_FILE
MOCK_KEEP_STATE_UPTIME=1
run --check --idle-only
assert_text 'Runtime Status[[:space:]]*: Unavailable \(stale state\)'
reject_text 'Achieved Upload|Achieved Download'
unset MOCK_KEEP_STATE_UPTIME
PXS_AUTORATE_STATE_FILE="$tmp/state"
export PXS_AUTORATE_STATE_FILE
MOCK_TC_MISSING=1
run --check -c
assert_text 'runtime not confirmed'
assert_text 'tc is not installed; QoSmate runtime verification unavailable'
reject_text 'Install tc now|Press Enter to continue'
MOCK_TC_MISSING=0
saved_qosmate_init="$PXS_QOSMATE_INIT"
PXS_QOSMATE_INIT="$tmp/missing-qosmate"
run --check -c
assert_text 'QoSmate is not installed; traffic shaping diagnostics unavailable'
reject_text 'Press Enter to continue|Install tc now'
PXS_QOSMATE_INIT="$saved_qosmate_init"
[ ! -e "$APK_MARKER" ] || fail 'check-only invoked package manager'
pass 'disabled/unknown autorate, missing/invalid state and optional dependencies'
# Exercise required dependency failures without relying on host packages.
awk '/^# ------- Start of the main routine/{exit} {print}' "$SCRIPT" >"$tmp/dependency-functions.sh"
mkdir "$tmp/empty-path"
cat >"$tmp/dependency-test.sh" <<'DEPS'
. "$1"
PXS_LOG_ACTIVE=0
CHECK_ONLY=1
CRON_MODE=0
PATH="$2"
pxs_is_openwrt() { return 1; }
check_dependencies
DEPS
actual=0
invoke "$tmp/dependency-test.sh" "$tmp/dependency-functions.sh" "$tmp/empty-path" >"$tmp/output" 2>&1 || actual=$?
[ "$actual" -eq 1 ] || fail 'missing required dependencies did not return 1'
assert_text 'iperf3 is required but not installed'
assert_text 'jq is required but not installed'
reject_text 'Install .*now|Press Enter to continue'
[ ! -e "$APK_MARKER" ] || fail 'missing required dependencies invoked package manager'
pass 'missing required dependencies fail without prompts or package installation'
cat >"$tmp/prompt-test.sh" <<'PROMPTS'
. "$1"
C_CYAN=$(printf '\033[36m')
C_RESET=$(printf '\033[0m')
PXS_LOG_ACTIVE=0
CHECK_ONLY=0
CRON_MODE=0
PATH="$2"
PXS_QOSMATE_INIT="$3"
scenario="$4"
pxs_is_openwrt() { return 1; }
if [ "$scenario" != iperf ]; then iperf3() { :; }; fi
if [ "$scenario" != jq ]; then jq() { :; }; fi
tc() { [ "$scenario" != tc ]; }
if [ "$scenario" = qos ]; then PXS_QOSMATE_INIT="$3.missing"; fi
check_dependencies
printf '\nPROMPT-CONTINUED\n'
PROMPTS
if command -v script >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1 &&
    tty_probe=$(printf '\n' | timeout 10 script -q -c 'if [ -t 0 ]; then printf PXS-TTY-OK; fi' /dev/null 2>/dev/null) &&
    printf '%s' "$tty_probe" | grep -q 'PXS-TTY-OK'; then
    if [ "$shell" = busybox ]; then prompt_shell='busybox ash'; else prompt_shell="$shell"; fi
    for scenario in iperf jq tc qos; do
        printf 'n\n' | timeout 10 script -q -c \
            "$prompt_shell $tmp/prompt-test.sh $tmp/dependency-functions.sh $tmp/empty-path $tmp/qosmate $scenario >$tmp/prompt-stdout" \
            /dev/null >"$tmp/output" 2>&1 || fail "$scenario pseudo-terminal prompt failed"
        case "$scenario" in
            iperf)
                assert_text 'Install iperf3 now\? \(y/N\):'
                if grep -q 'PROMPT-CONTINUED' "$tmp/prompt-stdout"; then fail 'missing iperf3 accepted'; fi ;;
            jq)
                assert_text 'Install jq now\? \(y/N\):'
                if grep -q 'PROMPT-CONTINUED' "$tmp/prompt-stdout"; then fail 'missing jq accepted'; fi ;;
            tc) assert_text 'Install tc now\? \(y/N\):'; grep -q 'PROMPT-CONTINUED' "$tmp/prompt-stdout" || fail 'tc prompt did not continue' ;;
            qos) assert_text 'Press Enter to continue\.\.\.'; grep -q 'PROMPT-CONTINUED' "$tmp/prompt-stdout" || fail 'QoSmate prompt did not continue' ;;
        esac
        if grep -Eq 'Install .*now|Press Enter to continue' "$tmp/prompt-stdout"; then
            fail "$scenario prompt leaked to redirected stdout"
        fi
    done
    printf 'n\n' | timeout 10 script -q -c \
        "$prompt_shell $tmp/prompt-test.sh $tmp/dependency-functions.sh $tmp/empty-path $tmp/qosmate tc 2>$tmp/prompt-stderr" \
        /dev/null >"$tmp/output" 2>&1 || fail 'redirected stderr prompt failed'
    grep -Fq 'Install tc now? (y/N):' "$tmp/prompt-stderr" || fail 'prompt missing from redirected stderr'
    if grep -F "$(printf '\033')" "$tmp/prompt-stderr" >/dev/null; then fail 'redirected prompt contains ANSI'; fi
    [ ! -e "$APK_MARKER" ] || fail 'prompt test invoked package manager'
    pass 'dependency prompts with redirected stdout and plain redirected stderr'
    if [ "$shell" = busybox ]; then pty_shell='busybox ash'; else pty_shell="$shell"; fi
    unset NO_COLOR PXS_COLOR
    : >"$CLEAR_MARKER"
    pty_command="TERM=xterm PXS_COLOR=true MOCK_IPERF_DELAY=2 $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export"
    printf 'RUN: interactive %s\n' "default summary"
    printf 'q\n' | timeout 15 script -q -c "$pty_command" /dev/null >"$tmp/pty-default" 2>&1 ||
        fail 'interactive benchmark failed'
    [ -s "$CLEAR_MARKER" ] || fail 'interactive final report did not clear the terminal'
    grep -F '[D] Detailed Report' "$tmp/pty-default" >/dev/null || fail 'interactive summary menu missing'
    grep -F "$esc" "$tmp/pty-default" >/dev/null || fail 'default interactive styling disappeared'
    : >"$CLEAR_MARKER"
    pty_command="TERM=xterm PXS_COLOR=true MOCK_IPERF_DELAY=2 $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export --no-color"
    printf 'RUN: interactive %s\n' "detailed report without color"
    printf 'd\nq\n' | timeout 15 script -q -c "$pty_command" /dev/null >"$tmp/pty-no-color" 2>&1 ||
        fail 'interactive --no-color benchmark failed'
    [ ! -s "$CLEAR_MARKER" ] || fail '--no-color emitted terminal clearing escapes'
    if grep -F "$esc" "$tmp/pty-no-color" >/dev/null; then fail 'interactive --no-color emitted ANSI'; fi
    grep -F ' | Detailed Test Report' "$tmp/pty-no-color" >/dev/null || fail 'interactive detail missing'
    # Keep script(1) off the parent terminal inside timeout's process group.
    # The child still gets a PTY. Interactive cases pipe their own answers.
    for mode in --cron-mode --silent; do
        : >"$CLEAR_MARKER"
        pty_command="TERM=xterm PXS_COLOR=true MOCK_IPERF_DELAY=2 $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export $mode"
        printf 'RUN: interactive %s\n' "$mode"
        timeout 15 script -q -c "$pty_command" /dev/null </dev/null >"$tmp/pty-$mode" 2>&1 ||
            fail "interactive $mode benchmark failed"
        [ ! -s "$CLEAR_MARKER" ] || fail "$mode cleared the terminal"
        if grep -F '[D] Detailed Report' "$tmp/pty-$mode" >/dev/null; then fail "$mode prompted"; fi
    done
    printf 'blocked\n' >"$tmp/pty-results-blocker"
    : >"$CLEAR_MARKER"
    pty_command="TERM=xterm PXS_COLOR=true PXS_RESULTS_DIR=\"$tmp/pty-results-blocker\" $pty_shell \"$SCRIPT\" --idle-only 1 --export"
    actual=0
    printf 'RUN: interactive %s\n' "idle export failure"
    timeout 15 script -e -q -c "$pty_command" /dev/null </dev/null >"$tmp/pty-idle-publication-failure" 2>&1 || actual=$?
    [ "$actual" -eq 1 ] || fail "idle-only publication failure returned $actual"
    [ ! -s "$CLEAR_MARKER" ] || fail 'failed interactive test cleared its diagnostic'
    sed -n '/\[ Final Test Report \]/,$p' "$tmp/pty-idle-publication-failure" >"$tmp/pty-idle-final"
    grep -Fq 'Idle test result publication failed' "$tmp/pty-idle-final" || fail 'idle publication cause missing from final report'
    unset NO_COLOR
    pty_install_bin="$tmp/pty-install-bin"
    pty_host_bin="$tmp/pty-host-bin"
    mkdir "$pty_install_bin"
    mkdir "$pty_host_bin"
    for tool in "$tmp/bin"/*; do
        name=${tool##*/}
        case "$name" in apk|iperf3) continue;; esac
        ln -s "$tool" "$pty_install_bin/$name"
    done
    old_ifs=$IFS
    IFS=:
    printf 'RUN: preparing isolated command path for dependency tests\n'
    for dir in $PXS_TEST_HOST_PATH; do
        [ -d "$dir" ] || continue
        for tool in "$dir"/*; do
            [ -x "$tool" ] || continue
            name=${tool##*/}
            case "$name" in apk|iperf3) continue;; esac
            [ -e "$pty_host_bin/$name" ] || ln -s "$tool" "$pty_host_bin/$name" 2>/dev/null || :
        done
    done
    IFS=$old_ifs
    cat >"$pty_install_bin/apk" <<'MOCK'
#!/bin/sh
case "$1" in
    update) exit 0 ;;
    add)
        [ "${2:-}" = iperf3 ] || exit 1
        printf 'add %s\n' "$2" >>"$PXS_PTY_APK_MARKER"
        if [ "${MOCK_APK_PUBLISH_IPERF:-1}" = 1 ]; then
            ln -sf "$PXS_PTY_IPERF_SOURCE" "$PXS_PTY_BIN/iperf3" || exit 1
        fi
        exit 0
        ;;
    *) exit 1 ;;
esac
MOCK
    chmod +x "$pty_install_bin/apk"
    pty_install_env="PATH=\"$pty_install_bin:$pty_host_bin\" MOCK_TC_MISSING=0 PXS_PTY_BIN=\"$pty_install_bin\" PXS_PTY_IPERF_SOURCE=\"$tmp/bin/iperf3\" PXS_PTY_APK_MARKER=\"$tmp/pty-apk-called\""
    : >"$CLEAR_MARKER"
    : >"$tmp/pty-apk-called"
    pty_command="$pty_install_env MOCK_APK_PUBLISH_IPERF=0 TERM=xterm PXS_COLOR=true $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export"
    actual=0
    printf 'RUN: interactive %s\n' "dependency recheck failure"
    printf 'y\nn\n' | timeout 15 script -e -q -c "$pty_command" /dev/null >"$tmp/pty-dependency-recheck-failure" 2>&1 || actual=$?
    [ "$actual" -eq 1 ] || fail "dependency recheck failure returned $actual"
    [ ! -s "$CLEAR_MARKER" ] || fail 'failed dependency recheck cleared the terminal'
    grep -Fq 'iperf3 installation skipped' "$tmp/pty-dependency-recheck-failure" ||
        fail 'dependency recheck failure was not reported'
    rm -f "$pty_install_bin/iperf3"
    : >"$CLEAR_MARKER"
    : >"$tmp/pty-apk-called"
    pty_command="$pty_install_env MOCK_APK_PUBLISH_IPERF=1 MOCK_IPERF_DELAY=2 TERM=xterm PXS_COLOR=true $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export"
    printf 'RUN: interactive %s\n' "benchmark after mock installation"
    printf 'y\nq\n' | timeout 15 script -e -q -c "$pty_command" /dev/null >"$tmp/pty-installed-success" 2>&1 ||
        fail 'benchmark after mocked dependency installation failed'
    [ "$(wc -l <"$CLEAR_MARKER")" -eq 1 ] || fail 'successful installed-dependency run should clear exactly once'
    rm -f "$pty_install_bin/iperf3"
    : >"$CLEAR_MARKER"
    : >"$tmp/pty-apk-called"
    pty_command="$pty_install_env MOCK_APK_PUBLISH_IPERF=1 MOCK_IPERF=busy TERM=xterm PXS_COLOR=true $pty_shell \"$SCRIPT\" -c 1 --no-idle --no-export --no-port-fallback --no-host-fallback --iperf-port 5201 --iperf-port-range 5201-5201"
    actual=0
    printf 'RUN: interactive %s\n' "failed benchmark after mock installation"
    printf 'y\n' | timeout 15 script -e -q -c "$pty_command" /dev/null >"$tmp/pty-installed-benchmark-failure" 2>&1 || actual=$?
    [ "$actual" -eq 1 ] || fail "installed-dependency benchmark failure returned $actual"
    [ ! -s "$CLEAR_MARKER" ] || fail 'failed benchmark after dependency install cleared diagnostics'
    NO_COLOR=1
    export NO_COLOR
    pass 'interactive clearing, dependency recheck/failure, cron/silent suppression and --no-color behavior'
else
    echo 'SKIP: compatible script and timeout required for pseudo-terminal prompt tests'
fi
cat >"$tmp/sleep-dependency-test.sh" <<'DEPS'
. "$1"
PXS_LOG_ACTIVE=0
CHECK_ONLY="${6:-1}"
CRON_MODE=0
PATH="$2"
PXS_QOSMATE_INIT="$3"
scenario="$4"
marker="$5"
pxs_is_openwrt() { [ "$scenario" != non_openwrt ]; }
iperf3() { :; }
jq() { :; }
tc() { :; }
sleep() {
    printf 'sleep %s\n' "$*" >>"$marker"
    [ "$scenario" != unsupported ]
}
if [ "$scenario" != apk_missing ]; then
    apk() {
        printf 'apk %s\n' "$*" >>"$marker"
        [ "$*" = 'info -e coreutils-sleep' ] && [ "$scenario" != package_missing ]
    }
fi
check_dependencies
DEPS
for scenario in ready package_missing unsupported apk_missing non_openwrt; do
    rm -f "$tmp/sleep-dependency-calls"
    actual=0
    invoke "$tmp/sleep-dependency-test.sh" "$tmp/dependency-functions.sh" "$tmp/empty-path" \
        "$tmp/qosmate" "$scenario" "$tmp/sleep-dependency-calls" >"$tmp/output" 2>&1 || actual=$?
    case "$scenario" in
        ready)
            [ "$actual" -eq 0 ] || fail 'available coreutils-sleep rejected'
            assert_text 'Installed \(fractional sleep available\)'
            printf 'apk info -e coreutils-sleep\nsleep 0.5\n' >"$tmp/sleep-dependency-expected"
            cmp -s "$tmp/sleep-dependency-expected" "$tmp/sleep-dependency-calls" || fail 'unexpected package or sleep check'
            ;;
        package_missing)
            [ "$actual" -eq 1 ] || fail 'missing coreutils-sleep accepted'
            assert_text 'coreutils-sleep is required on OpenWrt'
            printf 'apk info -e coreutils-sleep\n' >"$tmp/sleep-dependency-expected"
            cmp -s "$tmp/sleep-dependency-expected" "$tmp/sleep-dependency-calls" || fail 'unexpected package or sleep check'
            ;;
        unsupported)
            [ "$actual" -eq 1 ] || fail 'unsupported active sleep accepted'
            assert_text 'active sleep command does not support fractional seconds'
            ;;
        apk_missing)
            [ "$actual" -eq 1 ] || fail 'unavailable apk accepted'
            assert_text 'apk is unavailable'
            [ ! -e "$tmp/sleep-dependency-calls" ] || fail 'unexpected sleep check without apk'
            ;;
        non_openwrt)
            [ "$actual" -eq 0 ] || fail 'non-OpenWrt dependency check failed'
            reject_text 'COREUTILS-SLEEP'
            [ ! -e "$tmp/sleep-dependency-calls" ] || fail 'non-OpenWrt queried package or sleep'
            ;;
    esac
done
actual=0
invoke "$tmp/sleep-dependency-test.sh" "$tmp/dependency-functions.sh" "$tmp/empty-path" \
    "$tmp/qosmate" package_missing "$tmp/sleep-dependency-calls" 0 >"$tmp/output" 2>&1 || actual=$?
[ "$actual" -eq 1 ] || fail 'missing coreutils-sleep accepted outside check-only mode'
reject_text 'Install .*now|Press Enter to continue'
pass 'OpenWrt coreutils-sleep package and active command checks'
cat >"$tmp/host-key-test.sh" <<'HOSTKEY'
. "$1"
tr() {
    if [ "$1" = '[:upper:]' ]; then
        cat
    else
        command tr "$@"
    fi
}
TESTHOST=speedtest.nyc1.us.leaseweb.net
IPERF_FALLBACK_ENABLED=1
IPERF_FALLBACK_HOSTS_ENABLED=1
IPERF_FALLBACK_HOSTS='SPEEDTEST.NYC1.US.LEASEWEB.NET SPEEDTEST.NOCIX.NET speedtest.nocix.net FE80::1%WAN fe80::1%WAN fe80::1%wan'
pxs_iperf_candidate_hosts
HOSTKEY
invoke "$tmp/host-key-test.sh" "$tmp/dependency-functions.sh" >"$tmp/output" 2>&1 || fail 'host key normalization failed'
printf '%s\n' 'speedtest.nyc1.us.leaseweb.net' 'speedtest.nocix.net' 'FE80::1%WAN' 'fe80::1%wan' >"$tmp/host-key-expected"
cmp -s "$tmp/host-key-expected" "$tmp/output" || fail 'host normalization with unsupported tr character classes'
pass 'case-insensitive host deduplication with portable tr mapping'
rm -f "$PING_MARKER" "$IPERF_MARKER"
MOCK_BAD_UCI=1
expect_status 1 --check --idle-only
assert_text 'Invalid UCI config'
MOCK_BAD_UCI=0
expect_status 2 --check -auto
expect_status 2 -auto --check
expect_status 2 -auto
assert_text 'Unrecognized argument: -auto'
[ ! -e "$PING_MARKER" ] && [ ! -e "$IPERF_MARKER" ] || fail 'removed -auto option launched measurement workers'
expect_status 2 -qos-on
expect_status 2 -qos-off
expect_status 2 --check -c --iperf-port 65536
expect_status 2 --check -c --iperf-port 05201
expect_status 2 --check -c --iperf-port-range 5201-5217
expect_status 2 --check -c --iperf-port-range 999999999999-999999999999
expect_status 2 --check --idle-only --export-format invalid
[ ! -e "$PING_MARKER" ] && [ ! -e "$IPERF_MARKER" ] && [ ! -e "$AUTO_MARKER" ] || fail 'validation started a test'
pass 'invalid UCI, port/format validation and forbidden QoS/auto flags'
: >"$LOGGER_MARKER"
MOCK_LOGGER_STATUS=9
expect_status 2 --iperf-port 65536
assert_text 'iperf3 port must be between 1 and 65535'
reject_text 'LOGGER STDOUT|LOGGER STDERR'
grep -Fq 'error|[pXs-Speedtest-v3] iperf3 port must be between 1 and 65535|0|1|1|0|0|0' "$LOGGER_MARKER" || fail 'logger defaults or error routing'
LOG_WARNINGS=1 LOG_INFO=1
export LOG_WARNINGS LOG_INFO
: >"$LOGGER_MARKER"
expect_status 2 --iperf-port 65536
grep -Fq '|1|1|1|0|1|0' "$LOGGER_MARKER" || fail 'caller logging overrides'
unset LOG_WARNINGS LOG_INFO MOCK_LOGGER_STATUS
pass 'logger routing, overrides, output isolation and failure status preservation'
run --debug --idle-only 1 --silent --no-export
assert_text 'Debug mode enabled'
[ ! -e "$PING_MARKER" ] && [ ! -e "$IPERF_MARKER" ] || fail 'debug inspection started a measurement'
pass 'debug exits after configuration inspection'
run --idle-only 1 --silent --export-dir "$tmp/default-export" --export-format csv
assert_text 'Starting idle latency test'
assert_text 'Idle latency measurement completed'
[ -s "$PING_MARKER" ] || fail 'idle test did not invoke mock ping'
[ ! -e "$IPERF_MARKER" ] && [ ! -e "$tmp/default-results" ] && [ ! -e "$tmp/default-export" ] || fail 'idle-only unexpectedly used throughput or exported'
pass 'idle test defaults to no export even with directory and format options'
# Exercise the real renderer separately with a changing state fixture. The
# harness captures cursor sequences rather than requiring a real terminal.
awk '/^# ------- Start of the main routine/{exit} {print}' "$SCRIPT" >"$tmp/functions.sh"
# Exercise menu behavior even when the host lacks a PTY utility.
cat >"$tmp/compact-test.sh" <<'COMPACT'
# Colors are selected at source time, before individual reports redirect stdout.
export NO_COLOR=1
. "$1"
PXS_REPORT_FILE="$2/idle.cpu"
PXS_LOADED_REPORT="$2/load.cpu"
printf 'Test processes:   0.116\n    Shell only:   0.000\n' >"$PXS_REPORT_FILE"
printf 'Test processes:   2.329\n    Shell only:   0.010\n' >"$PXS_LOADED_REPORT"
PXS_SUMMARY_QOS='HFSC | FQ_CODEL | CAKE'
PXS_AUTORATE_STATE=off
TESTIDLE=1 IDLEDUR=15 TESTSPEED=2 SPEEDDUR=60 MAXSTREAMS=4
PXS_SUMMARY_DL=861.72 PXS_SUMMARY_UL=21.35
CONFIGURED_HOST=example.test EFFECTIVE_HOST=example.test
CONFIGURED_PORT=5201 EFFECTIVE_PORT=5208
PINGHOST1=one PINGHOST2=two PINGHOST3=three
BASELINE1='9.662,10.134,10.217,10.542,11.893,0.00,,16'
BASELINE2='8.000,9.000,10.000,12.000,13.000,0.00,,16'
BASELINE3=',,,,,100.00,,0'
PINGFILE1=one PINGFILE2=two PINGFILE3=three
pxs_ping_export_stats() {
    case "$1" in
        one) printf '10.196,12.916,13.074,15.097,19.717,0.00,,61' ;;
        two) printf ',,9.000,,,1.50,,60' ;;
        three) printf ',,,,,,,0' ;;
    esac
}
PXS_SUMMARY_ROWS=$(pxs_summary_rows Bidirectional) || exit 1
PXS_EXPORT_STATUS=published
PXS_VERBOSE=0 CRON_MODE=0 backend_failed=0
pxs_compact_enabled </dev/null && exit 1
# Simulate a terminal, but exercise the real title, configuration and pager.
pxs_report_terminal() { return 0; }
pxs_clear_screen() { printf '\nCLEAR\n'; }
stty() { echo '90 109'; }
QOSMATE_MISSING=1 PXS_EXPORT=0 PXS_EXPORT_STATUS='' IDLEONLY=0
TESTPROTO=-4 TEST_BACKEND=iperf3 SHOW_PROGRESS=1
IPERF_FALLBACK_ENABLED=1 IPERF_FALLBACK_RANGE=5201-5210 IPERF_FALLBACK_HOSTS_ENABLED=0
clock="$2/clock"
date() { echo call >>"$clock"; echo '12/30/26 - 08:15:06 AM'; }
printf 'q\n' | pxs_final_report >"$2/summary" || exit 1
[ "$(grep -c 'Test Completed' "$2/summary")" -eq 1 ] || exit 1
for s in 'example.test:5208' '861.72 Mbps' '21.35 Mbps' '+2.86' '-1.00' '1.50%' '2.329%' '0.010%'; do
    grep -F -e "$s" "$2/summary" >/dev/null || exit 1
done
grep -Eq 'three +N/A +N/A +N/A +N/A' "$2/summary" || exit 1
grep -F 'Detailed Test Report' "$2/summary" && exit 1
grep -Eq 'Target +Idle +Loaded +Delta +Loss' "$2/summary" || exit 1
[ "$(grep -cE '^={58}$' "$2/summary")" -eq 2 ] || exit 1
: >"$clock"
printf 'D\n' | pxs_final_report >"$2/detail" || exit 1
grep -F "pXs-Speedtest $PXS_SPEEDTEST_VERSION | Detailed Test Report" "$2/detail" >/dev/null || exit 1
[ "$(grep -c 'Date / Time.*08:15:06 AM' "$2/detail")" -eq 2 ] || exit 1
[ "$(wc -l <"$clock")" -eq 1 ] || exit 1
grep -Eq '^ +Version +:' "$2/detail" && exit 1
PXS_VERBOSE=1
pxs_final_report >"$2/verbose" || exit 1
grep -F 'Detailed Test Report' "$2/verbose" >/dev/null || exit 1
grep -F 'Test Completed' "$2/verbose" && exit 1
PXS_VERBOSE=0 TESTSPEED=1
PXS_SUMMARY_ROWS="$(pxs_summary_rows Download)
$(pxs_summary_rows Upload)" || exit 1
cat "$PXS_REPORT_FILE" >>"$PXS_LOADED_REPORT"
pxs_compact_report >"$2/sequential" || exit 1
grep -Eq 'Download +Test CPU +2.329%' "$2/sequential" || exit 1
grep -Eq 'Upload +Test CPU +0.116%' "$2/sequential" || exit 1
grep -Eq '^  Download$' "$2/sequential" || exit 1
grep -Eq '^  Upload$' "$2/sequential" || exit 1
[ "$(grep -c 'Target .*Idle .*Loaded .*Delta .*Loss' "$2/sequential")" -eq 2 ] || exit 1
TESTIDLE=0
pxs_summary_rows Bidirectional >"$2/loaded-only" || exit 1
grep -Eq 'one +10\.20 +13\.07 +19\.72 +0\.00%' "$2/loaded-only" || exit 1
TESTIDLE=1 TESTSPEED=0 IDLEONLY=1
printf '\n' | pxs_final_report >"$2/idle" || exit 1
grep -F '0.116%' "$2/idle" >/dev/null || exit 1
grep -Eq 'Throughput|Loaded|Delta|IdleLoss' "$2/idle" && exit 1
grep -Eq 'Target +Min +Avg +Max +Loss' "$2/idle" || exit 1
grep -Eq 'one +9\.66 +10\.22 +11\.89 +0\.00%' "$2/idle" || exit 1
grep -Eq 'three +N/A +N/A +N/A +100\.00%' "$2/idle" || exit 1
# Validate color boundaries without depending on terminal capabilities.
C_GREEN='<green>' C_RESET='</>' C_BRIGHT_RED='<red>' C_MUTED='<muted>'
pxs_summary_rows Idle >"$2/colors" || exit 1
grep -Eq '<green> +10\.22</>' "$2/colors" || exit 1
grep -Eq '<red> +100\.00%</>' "$2/colors" || exit 1
grep -Eq '<muted> +N/A</>' "$2/colors" || exit 1
exit 0
COMPACT
# Keep preview files separate from export paths checked by later tests.
mkdir "$tmp/compact-fixture" || fail 'cannot create compact fixture directory'
invoke "$tmp/compact-test.sh" "$tmp/functions.sh" "$tmp/compact-fixture" >"$tmp/compact-log" 2>&1 ||
    fail 'compact report, signed latency, idle, detail and verbose selection'
pass 'compact report, signed latency, idle, detail and verbose selection'

cat >"$tmp/render-test.sh" <<'RENDER'
. "$1"
PXS_COLOR_ENABLED=1
PXS_AUTORATE_STATE_FILE="$2"
output="$3"
TIMER_PID=''
trap 'kill_timer' EXIT
trap 'exit 1' HUP INT TERM
wait_for() {
    n=0
    until grep -Eq "$1" "$output"; do
        n=$((n + 1))
        [ "$n" -lt 8 ] || return 1
        sleep 1
    done
}
[ "$(pxs_autorate_runtime live | wc -l)" -eq 12 ] || exit 1
print_timer 30 "$(date +%s)" bar 1 >"$output" &
TIMER_PID=$!
wait_for 'Achieved Upload[[:space:]]*: 34 Kbps' || exit 1
# Simulate a transient missing/incomplete state followed by a new sample.
mv "$2" "$2.good" || exit 1
wait_for 'Runtime Status.*Unavailable' || exit 1
[ "$(pxs_autorate_runtime live | wc -l)" -eq 12 ] || exit 1
sed 's/^achieved_ul=.*/achieved_ul=25000/' "$2.good" >"$2.next" || exit 1
mv "$2.next" "$2" || exit 1
wait_for 'Achieved Upload[[:space:]]*: 25 Mbps' || exit 1
kill_timer keep
grep -F "$(printf '\033[14A')" "$output" >/dev/null || exit 1
# A discarded frame erases itself before the parent prints the next warning.
print_timer 30 "$(date +%s)" countdown 1 >"$output" &
TIMER_PID=$!
wait_for 'Test Running with' || exit 1
kill_timer
[ "$(tail -c 9 "$output")" = "$(printf '\033[13A\r\033[J')" ] || exit 1
# Disabled autorate retains a normal timer without runtime rows.
print_timer 30 "$(date +%s)" bar 0 >"$output" &
TIMER_PID=$!
wait_for 'Elapsed:' || exit 1
kill_timer keep
if grep -F 'QoS Autorate Runtime' "$output" >/dev/null; then exit 1; fi
RENDER
cp "$tmp/state" "$tmp/live-state"
refresh_state_uptime "$tmp/live-state" || fail 'could not refresh renderer state fixture'
invoke "$tmp/render-test.sh" "$tmp/functions.sh" "$tmp/live-state" "$tmp/frames" >"$tmp/output" 2>&1 || fail 'live renderer fixture (inspect terminal frame logic)'
: >"$LOGGER_MARKER"
run --idle-only 1 --no-export
idle_run_id=$(sed -n 's/^log|\[pXs-Speedtest-v3\] Run \([0-9][0-9]*-[0-9][0-9]*\): idle phase started (1s)|.*/\1/p' "$LOGGER_MARKER")
[ -n "$idle_run_id" ] || fail 'missing idle phase start log'
grep -Fq "log|[pXs-Speedtest-v3] Run $idle_run_id: idle phase completed successfully|" "$LOGGER_MARKER" || fail 'missing matching idle phase completion log'
pass 'idle start and completion logging with matching run ID'
reject_text 'QoS Autorate Runtime|Elapsed:|Test Running with'
if grep -F "$(printf '\033')" "$tmp/output" >/dev/null; then fail 'noninteractive cursor escapes'; fi
pass 'live autorate frames, state changes, cleanup and noninteractive suppression'
assert_text '\[ QoS Autorate Results \]'
assert_text 'observations \| .* polling interval'
# Exercise the bufferbloat renderer with real ping parsing and injected palette
# tokens, then confirm the identical plain report when colors are disabled.
cat >"$tmp/bufferbloat-color.sh" <<'BLOAT'
. "$1"
fixture="$2"
printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n1 packets transmitted, 1 packets received, 0%% packet loss\n' >"$fixture"
baseline='8,8,8,8,8,0.00,0,1'
pxs_bufferbloat_row 8.8.8.8 "$baseline" "$fixture" >"$fixture.plain"
if grep -F "$(printf '\033')" "$fixture.plain" >/dev/null; then exit 1; fi
grep -F 'Avg:    8.000 -> 12.000 ms  (delta +4.000 ms)' "$fixture.plain" >/dev/null || exit 1
C_RESET='</>'; C_GREEN='<G>'; C_CYAN='<C>'; C_ORANGE='<O>'
C_RED='<R>'; C_BRIGHT_RED='<B>'; C_MUTED='<M>'; C_PURPLE='<P>'
pxs_bufferbloat_row 8.8.8.8 "$baseline" "$fixture" >"$fixture.color"
grep -F '<P>8.8.8.8</>' "$fixture.color" >/dev/null || exit 1
grep -F '<G>8.000</> -> <G>12.000</> ms  (delta <G>+4.000</> ms)' "$fixture.color" >/dev/null || exit 1
grep -F 'Loss:   <G>0.00</> -> <G>0.00</>' "$fixture.color" >/dev/null || exit 1
sed 's/<[GCORBMP]>//g; s#</>##g' "$fixture.color" >"$fixture.stripped"
cmp -s "$fixture.plain" "$fixture.stripped" || exit 1
for pair in '18:<C>+6.000' '23:<O>+11.000' '33:<R>+21.000' '63:<B>+51.000' '7:<G>-5.000'; do
    value=${pair%%:*}
    expected=${pair#*:}
    printf '64 bytes from mock: icmp_seq=1 ttl=64 time=%s ms\n' "$value" >"$fixture"
    pxs_bufferbloat_row 8.8.8.8 '12,12,12,12,12,0.00,0,1' "$fixture" >"$fixture.color"
    grep -F "(delta $expected</> ms)" "$fixture.color" >/dev/null || exit 1
done
: >"$fixture"
pxs_bufferbloat_row 8.8.8.8 '' "$fixture" >"$fixture.color"
grep -F '(delta <M>N/A</> ms)' "$fixture.color" >/dev/null || exit 1
BLOAT
invoke "$tmp/bufferbloat-color.sh" "$tmp/functions.sh" "$tmp/bloat-ping" >"$tmp/output" 2>&1 || fail 'bufferbloat color fixture'
pass 'bufferbloat semantic colors, signed deltas, missing data and unchanged plain text'
cat >"$tmp/ping-loss-test.sh" <<'LOSS'
. "$1"
fixture="$2"
for summary in \
    '4 packets transmitted, 3 received, 25% packet loss, time 3000ms' \
    '4 packets transmitted, 3 packets received, 25% packet loss'; do
    printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n%s\n' "$summary" >"$fixture"
    stats=$(pxs_ping_export_stats "$fixture") || exit 1
    [ "$stats" = '12.000,12.000,12.000,12.000,12.000,25.00,0.000,1' ] || exit 1
    summarize_pings "$fixture" mock >"$fixture.summary"
    grep -F '1 replies, 25.00% packet loss' "$fixture.summary" >/dev/null || exit 1
    pxs_bufferbloat_row mock "$stats" "$fixture" >"$fixture.report"
    grep -F 'Loss:   25.00 -> 25.00 %' "$fixture.report" >/dev/null || exit 1
done
for summary in '1 packets transmitted, 0 received, 100% packet loss' \
               '1 packets transmitted, 0 packets received, 100% packet loss'; do
    printf '%s\n' "$summary" >"$fixture"
    [ "$(pxs_ping_export_stats "$fixture")" = ',,,,,100.00,,0' ] || exit 1
    summarize_pings "$fixture" mock >"$fixture.summary"
    grep -F '0 replies, 100.00% packet loss' "$fixture.summary" >/dev/null || exit 1
done
printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n11 packets transmitted, 11 received, 0%% packet loss, time 10002ms\n' >"$fixture"
[ "$(pxs_ping_export_stats "$fixture")" = '12.000,12.000,12.000,12.000,12.000,0.00,0.000,1' ] || exit 1
summarize_pings "$fixture" mock >"$fixture.summary"
grep -F '1 replies, 0.00% packet loss' "$fixture.summary" >/dev/null || exit 1
: >"$fixture"
summarize_pings "$fixture" mock >"$fixture.summary"
grep -F '0 replies, N/A packet loss' "$fixture.summary" >/dev/null || exit 1
printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n' >"$fixture"
stats=$(pxs_ping_export_stats "$fixture") || exit 1
[ "$stats" = '12.000,12.000,12.000,12.000,12.000,,0.000,1' ] || exit 1
pxs_bufferbloat_row mock "$stats" "$fixture" >"$fixture.report"
grep -F 'Loss:   N/A -> N/A %' "$fixture.report" >/dev/null || exit 1
summarize_pings "$fixture" mock >"$fixture.summary"
grep -F '1 replies, N/A packet loss' "$fixture.summary" >/dev/null || exit 1
for summary in \
    '0 packets transmitted, 0 received, 0% packet loss' \
    '1 packets transmitted, 2 received, 0% packet loss' \
    'bad packets transmitted, 1 received, 0% packet loss' \
    '1 packets transmitted, unknown received, 0% packet loss'; do
    printf '64 bytes from mock: icmp_seq=1 ttl=64 time=12.0 ms\n%s\n' "$summary" >"$fixture"
    [ "$(pxs_ping_export_stats "$fixture")" = '12.000,12.000,12.000,12.000,12.000,,0.000,1' ] || exit 1
    summarize_pings "$fixture" mock >"$fixture.summary"
    grep -F '1 replies, N/A packet loss' "$fixture.summary" >/dev/null || exit 1
done
LOSS
invoke "$tmp/ping-loss-test.sh" "$tmp/functions.sh" "$tmp/loss-ping" >"$tmp/output" 2>&1 || fail 'WSL and BusyBox ping loss fixtures'
pass 'WSL and BusyBox ping loss, invalid counters, zero replies and missing summaries'
if command -v busybox >/dev/null 2>&1 && busybox ash -c ':' >/dev/null 2>&1; then
    busybox ash "$tmp/ping-loss-test.sh" "$tmp/functions.sh" "$tmp/loss-ping" >"$tmp/output" 2>&1 || fail 'BusyBox ash ping loss fixtures'
    pass 'ping loss fixtures with BusyBox ash and its resolved awk'
fi
# Deterministic percentiles independent of the state file's update frequency.
cat >"$tmp/autorate-fixture" <<'FIXTURE'
0.000,6000,25000,250000,10000,200000,100,110,40,80,-10
0.500,6000,30000,300000,20000,250000,200,110,66,83,90
1.000,6001,35000,350000,30000,300000,300,110,85,86,190
1.500,6001,40000,400000,40000,350000,400,110,100,88,290
FIXTURE
cat >"$tmp/stat-test.sh" <<'STAT'
. "$1"
PXS_AUTORATE_FILE="$2"
PXS_AUTORATE_STATS=$(pxs_autorate_statistics) || exit 1
printf '%s\n' "$PXS_AUTORATE_STATS" | grep -Fx 'latency_ms 4 10.000 10.000 25.000 25.000 40.000 40.000' >/dev/null || exit 1
printf '%s\n' "$PXS_AUTORATE_STATS" | grep -Fx 'latency_delta_ms 4 -1.000 -1.000 14.000 14.000 29.000 29.000' >/dev/null || exit 1
printf '%s\n' "$PXS_AUTORATE_STATS" | grep -Fx 'shaping_dl_mbps 4 250.000 250.000 325.000 325.000 400.000 400.000' >/dev/null || exit 1
PXS_AUTORATE_SAMPLE_INTERVAL=0.5
pxs_export_autorate
STAT
invoke "$tmp/stat-test.sh" "$tmp/functions.sh" "$tmp/autorate-fixture" >"$tmp/output" 2>&1 || fail 'autorate distribution fixture'
if command -v jq >/dev/null 2>&1; then
    jq -e '.observation_count == 4 and .summary.latency_ms.p90 == 40 and .summary.latency_delta_ms.min == -1 and (.samples|length) == 4 and .samples[0][10] == -1 and .samples[1][0] == 0.5' "$tmp/output" >/dev/null || fail 'autorate JSON statistics or samples'
fi
MOCK_AUTORATE=0
run --idle-only 1 --silent --export --export-format performance --export-dir "$tmp/autorate-off"
reject_text 'QoS Autorate Results|QoS Autorate Runtime'
if command -v jq >/dev/null 2>&1; then
    jq -e '.autorate_state == "off" and (has("autorate") | not) and (has("autorate_config") | not)' "$tmp/autorate-off"/performance/*.json >/dev/null || fail 'disabled autorate unexpectedly exported'
fi
MOCK_AUTORATE=1
mv "$tmp/state" "$tmp/state.good"
run --idle-only 1 --silent --export --export-format performance --export-dir "$tmp/autorate-missing"
assert_text 'No valid autorate observations collected'
if command -v jq >/dev/null 2>&1; then
    jq -e '.autorate.observation_count == 0 and .autorate.summary == {} and .autorate.samples == [] and .autorate_config.interval_ms == 250' "$tmp/autorate-missing"/performance/*.json >/dev/null || fail 'missing autorate observations fabricated or configuration lost'
fi
mv "$tmp/state.good" "$tmp/state"
# The collector itself must refresh independently of the display and stop
# without leaving a worker or temporary file behind.
cat >"$tmp/collector-test.sh" <<'COLLECT'
. "$1"
PXS_AUTORATE_STATE_FILE="$2"
trap 'pxs_autorate_discard' EXIT
trap 'exit 1' HUP INT TERM
PXS_AUTORATE_ENABLED=1
pxs_autorate_begin
[ -n "$PXS_AUTORATE_PID" ] && [ -s "$PXS_AUTORATE_FILE" ] || exit 1
sed 's/^latency=.*/latency=156/' "$2" >"$2.next" || exit 1
mv "$2.next" "$2" || exit 1
n=0
until grep -q ',156,' "$PXS_AUTORATE_FILE"; do
    n=$((n + 1))
    [ "$n" -lt 8 ] || exit 1
    sleep 1
done
pxs_autorate_stop
[ -z "$PXS_AUTORATE_PID" ] && [ "$(wc -l <"$PXS_AUTORATE_FILE")" -ge 2 ] || exit 1
sample_file="$PXS_AUTORATE_FILE"
pxs_autorate_discard
[ ! -e "$sample_file" ] || exit 1
PXS_AUTORATE_ENABLED=0
pxs_autorate_begin
[ -z "$PXS_AUTORATE_FILE$PXS_AUTORATE_PID" ] || exit 1
COLLECT
cp "$tmp/state" "$tmp/collector-state"
refresh_state_uptime "$tmp/collector-state" || fail 'could not refresh collector state fixture'
invoke "$tmp/collector-test.sh" "$tmp/functions.sh" "$tmp/collector-state" >"$tmp/output" 2>&1 || fail 'autorate collector refresh and cleanup'
pass 'autorate distributions, raw performance data, conditional collector and cleanup'
sed 's/^state_uptime=.*/state_uptime=1/' "$tmp/state" >"$tmp/stale-sample-state" || fail 'could not create stale sampler fixture'
cat >"$tmp/stale-sample-test.sh" <<'STALE'
. "$1"
PXS_AUTORATE_STATE_FILE="$2"
PXS_AUTORATE_PHASE_START=0
if pxs_autorate_sample >"$3"; then exit 1; fi
[ ! -s "$3" ]
STALE
invoke "$tmp/stale-sample-test.sh" "$tmp/functions.sh" "$tmp/stale-sample-state" "$tmp/stale-sample-output" ||
    fail 'stale Autorate sample was accepted'
pass 'stale Autorate state is excluded from phase observations'
if command -v busybox >/dev/null 2>&1 && busybox ash -c ':' >/dev/null 2>&1; then
    busybox ash "$tmp/stale-sample-test.sh" "$tmp/functions.sh" "$tmp/stale-sample-state" "$tmp/stale-sample-output" ||
        fail 'BusyBox ash accepted a stale Autorate sample'
    pass 'BusyBox ash rejects stale Autorate samples'
fi
has_performance_mode() {
    # Only the fixed permission prefix is read, not the filename.
    # shellcheck disable=SC2012
    mode=$(LC_ALL=C ls -ld "$1" | cut -c1-10)
    case "$2:$mode" in
        0644:-rw-r--r--|0600:-rw-------) return 0 ;;
        *) return 1 ;;
    esac
}
: >"$tmp/mode-fixture"
chmod 600 "$tmp/mode-fixture"
has_performance_mode "$tmp/mode-fixture" 0600 || fail '0600 permission not recognized'
if has_performance_mode "$tmp/mode-fixture" 0644; then fail 'incorrect 0644 permission accepted'; fi
chmod 644 "$tmp/mode-fixture"
has_performance_mode "$tmp/mode-fixture" 0644 || fail '0644 permission not recognized'
if has_performance_mode "$tmp/mode-fixture" 0600; then fail 'incorrect 0600 permission accepted'; fi
for format in csv jsonl both performance all; do
    target="$tmp/$format"
    MOCK_MODE=0644
    [ "$format" != performance ] || MOCK_MODE=0600
    run --idle-only 1 --silent --export --export-dir "$target" --export-format "$format"
    case "$format" in
        csv|both|all) [ -s "$target/history.csv" ] || fail "$format CSV missing" ;;
        *) [ ! -e "$target/history.csv" ] || fail "$format unexpected CSV" ;;
    esac
    case "$format" in
        jsonl|both|all) [ -s "$target/history.jsonl" ] || fail "$format JSONL missing" ;;
        *) [ ! -e "$target/history.jsonl" ] || fail "$format unexpected JSONL" ;;
    esac
    case "$format" in
        performance|all)
            set -- "$target"/performance/*.json
            [ "$#" -eq 1 ] && [ -s "$1" ] || fail "$format performance missing"
            has_performance_mode "$1" "$MOCK_MODE" || fail "incorrect performance permissions: expected $MOCK_MODE" ;;
        *) [ ! -e "$target/performance" ] || fail "$format unexpected performance" ;;
    esac
done
MOCK_MODE=0644
pass 'all five export selections and performance permissions'
# Preserve both historical CSV layouts; never invent an Autorate state.
mkdir "$tmp/legacy"
cut -d, -f1-40 "$tmp/all/history.csv" >"$tmp/legacy/history.csv"
sed -n '2p' "$tmp/all/history.csv" | cut -d, -f1-10,12-31,40 >>"$tmp/legacy/history.csv"
cp "$tmp/legacy/history.csv" "$tmp/legacy-original.csv"
MOCK_AUTORATE=0
run --idle-only 1 --silent --export --export-format all --export-dir "$tmp/legacy"
awk -F, 'NR==1 {if(NF!=41 || $41!="autorate_state")exit 1}
         NR==2 || NR==3 {if(NF!=41 || $41!="unknown" || $40!="ok")exit 1}
         NR==4 {if(NF!=41 || $41!="off" || $40!="ok")exit 1}
         END {if(NR!=4)exit 1}' "$tmp/legacy/history.csv" || fail 'CSV migration or explicit disabled state'
set -- "$tmp/legacy"/history.csv.pre-autorate.*.bak
if [ "$#" -ne 1 ] || ! cmp -s "$1" "$tmp/legacy-original.csv"; then
    fail 'original history backup'
fi
reject_text 'QoS Autorate Results|QoS Autorate Runtime'
if command -v jq >/dev/null 2>&1; then
    jq -e '.autorate_state == "off" and (has("autorate") | not)' "$tmp/legacy/history.jsonl" >/dev/null || fail 'JSONL disabled state'
    jq -e '.autorate_state == "off" and (has("autorate") | not)' "$tmp/legacy"/performance/*.json >/dev/null || fail 'performance disabled state'
fi
MOCK_AUTORATE=unknown
run --idle-only 1 --silent --export --export-format all --export-dir "$tmp/unknown-state"
reject_text 'QoS Autorate Results|QoS Autorate Runtime'
awk -F, 'NR==2 {if($41!="unknown")exit 1}' "$tmp/unknown-state/history.csv" || fail 'CSV unknown state'
if command -v jq >/dev/null 2>&1; then
    jq -e '.autorate_state == "unknown" and (has("autorate") | not)' "$tmp/unknown-state/history.jsonl" >/dev/null || fail 'JSONL unknown state'
fi
MOCK_AUTORATE=1
pass 'explicit on/off/unknown state and non-destructive CSV migration'
if command -v jq >/dev/null 2>&1; then
    jq -e '.phase == "idle" and .status == "ok" and .autorate_state == "on" and (has("autorate") | not)' "$tmp/all/history.jsonl" >/dev/null || fail 'idle JSONL invalid or schema changed'
    jq -e '.autorate_state == "on" and .autorate.observation_count >= 1 and (.autorate.samples|length) == .autorate.observation_count and .autorate.summary.shaping_ul_mbps.median == 40.043 and .autorate.summary.latency_ms.p90 == 12.3' "$tmp/all"/performance/*.json >/dev/null || fail 'idle autorate performance export'
    jq -e '.autorate_config | .interval_ms == 250 and
        .reflectors == ["8.8.8.8","8.8.4.4"] and
        .persistent_history == true and .log_changes == false and
        .history_location == "/etc/qosmate.d/autorate_hourly.csv" and
        .configured_ul_kbps == 40000 and .configured_dl_kbps == 900000 and
        .base_ul == {"mode":"auto","percent_of_configured":100,"kbps":null} and
        .min_ul == {"mode":"fixed","percent_of_configured":null,"kbps":25043} and
        .min_dl.kbps == 250000 and .max_dl.percent_of_configured == 105 and
        .increase_threshold_ms == 5 and .decrease_threshold_ms == 15 and
        .increase_wait_seconds == 2 and .decrease_wait_seconds == 1 and
        .increase_factor_pct == 102 and .decrease_factor_pct == 85' "$tmp/all"/performance/*.json >/dev/null || fail 'saved autorate configuration and exact rate units'
    # OpenWrt's minimal jq can omit Oniguruma. Guard the serializer against
    # introducing regex-dependent jq builtins even on full-featured hosts.
    if awk '/PXS_AUTORATE_CONFIG_JSON=\$\(jq/{active=1} active{print} active && /\|\| PXS_AUTORATE_CONFIG_JSON=/{exit}' "$SCRIPT" \
        | grep -Eq '(test|match|capture|scan|splits|sub|gsub)\('; then
        fail 'Autorate configuration serializer requires jq regex support'
    fi
    pass 'recorded Autorate configuration snapshot (regex-free jq)'
    # Automatic baseline: the legacy test_idle=0/idle_duration=7 fixture
    # still collects 15s, and -t controls only throughput.
    MOCK_IPERF=ok
    : >"$PING_MARKER"
    baseline_start=$(date +%s)
    run_with_state_refresh -t 1 --silent --export --export-format all --export-dir "$tmp/baseline"
    baseline_elapsed=$(($(date +%s) - baseline_start))
    [ "$baseline_elapsed" -ge 15 ] || fail 'automatic baseline finished before 15 seconds'
    [ "$(wc -l <"$PING_MARKER")" -eq 6 ] || fail 'baseline and loaded phases did not each start three pings'
    assert_text 'Bufferbloat Analysis'
    assert_text 'Avg:.*12\.000 -> 12\.000 ms.*\+0\.000'
    awk '/CPU Load: / && !seen++ {if ($(NF-1)+0 < 8) exit 1} END {if(!seen) exit 1}' "$tmp/output" || fail 'automatic baseline CPU sampling did not continue'
    jq -se 'length == 2 and .[0].phase == "idle" and .[0].seconds == 15 and .[1].phase == "concurrent" and .[1].seconds == 1 and .[0].run_id == .[1].run_id' "$tmp/baseline/history.jsonl" >/dev/null || fail 'automatic baseline phase linkage/duration'
    [ "$(wc -l <"$tmp/baseline/history.csv")" -eq 3 ] || fail 'baseline CSV rows'
    [ "$(find "$tmp/baseline/performance" -name '*.json' | wc -l)" -eq 2 ] || fail 'baseline performance phases'
    jq -se '[.[] | select(.phase == "idle")][0] | .autorate.observation_count >= 2 and ([.autorate.samples[][0]] | max) >= 12' "$tmp/baseline"/performance/*.json >/dev/null || fail 'automatic baseline samples did not span the phase'
    MOCK_BASELINE_DURATION=2 run -c 1 --silent --export --export-format jsonl --export-dir "$tmp/baseline-override"
    jq -se 'length == 2 and .[0].phase == "idle" and .[0].seconds == 2 and .[1].phase == "concurrent" and .[1].seconds == 1' "$tmp/baseline-override/history.jsonl" >/dev/null || fail 'configured baseline duration not applied'
    MOCK_PING_FORMAT=iputils run -c 1 -i 1 --silent --export --export-format both --export-dir "$tmp/iputils-loss"
    assert_text 'Loss:[[:space:]]*25\.00 -> 25\.00 %'
    assert_text '1 replies, 25\.00% packet loss'
    jq -se 'length == 2 and all(.[]; .primary.loss_pct == 25 and .secondary.loss_pct == 25 and .tertiary.loss_pct == 25)' "$tmp/iputils-loss/history.jsonl" >/dev/null || fail 'WSL packet loss JSONL export'
    awk -F, 'NR>1 && ($21!=25 || $29!=25 || $37!=25) {exit 1} END {if(NR!=3) exit 1}' "$tmp/iputils-loss/history.csv" || fail 'WSL packet loss CSV export'
    : >"$PING_LOCALE_MARKER"
    MOCK_REQUIRE_C_LOCALE=1 MOCK_PING_FORMAT=iputils LC_ALL=fr_FR.UTF-8 \
        run -c 1 -i 1 --silent --export --export-format jsonl --export-dir "$tmp/locale-loss"
    [ "$(wc -l <"$PING_LOCALE_MARKER")" -eq 6 ] || fail 'expected six locale-controlled ping workers'
    if grep -vx C "$PING_LOCALE_MARKER" >/dev/null; then fail 'ping worker did not use C locale'; fi
    assert_text 'Loss:[[:space:]]*25\.00 -> 25\.00 %'
    jq -se 'length == 2 and all(.[]; .primary.loss_pct == 25 and .secondary.loss_pct == 25 and .tertiary.loss_pct == 25 and .primary.samples == 1)' "$tmp/locale-loss/history.jsonl" >/dev/null || fail 'localized parent ping samples or loss'
    decimal_locale=''
    for candidate in fr_FR.UTF-8 fr_FR.utf8 de_DE.UTF-8 de_DE.utf8; do
        decimal_probe=$(LC_ALL="$candidate" awk 'BEGIN { printf "%.2f", 1.5 }' 2>/dev/null) || continue
        if [ "$decimal_probe" = '1,50' ]; then decimal_locale="$candidate"; break; fi
    done
    if [ -n "$decimal_locale" ]; then
        LC_ALL="$decimal_locale" MOCK_PING_FORMAT=iputils \
            run --idle-only 1 --silent --export --export-format all --export-dir "$tmp/decimal-idle-only"
        awk -F, 'NF!=41 {exit 1} NR==2 && ($21!=25 || $29!=25 || $37!=25) {exit 1}
            END {if(NR!=2) exit 1}' "$tmp/decimal-idle-only/history.csv" || fail 'decimal-locale idle-only CSV schema or loss'
        jq -se 'length == 1 and .[0].phase == "idle" and .[0].primary.loss_pct == 25 and
            .[0].secondary.loss_pct == 25 and .[0].tertiary.loss_pct == 25' \
            "$tmp/decimal-idle-only/history.jsonl" >/dev/null || fail 'decimal-locale idle-only JSONL'
        jq -se 'length == 1 and .[0].phase == "idle" and .[0].ping.primary_ms == [12] and
            (.[0].cpu.cores | type) == "array"' "$tmp/decimal-idle-only"/performance/*.json >/dev/null ||
            fail 'decimal-locale idle-only performance sidecar'
        LC_ALL="$decimal_locale" MOCK_PING_FORMAT=iputils \
            run -c 1 -i 1 --silent --export --export-format all --export-dir "$tmp/decimal-locale"
        awk -F, 'NF!=41 {exit 1} NR>1 && ($21!=25 || $29!=25 || $37!=25) {exit 1}
            END {if(NR!=3) exit 1}' "$tmp/decimal-locale/history.csv" || fail 'decimal-locale CSV schema or loss'
        jq -se 'length == 2 and .[0].phase == "idle" and .[1].phase == "concurrent" and
            .[1].download_mbps > 0 and .[1].upload_mbps > 0 and
            all(.[]; .primary.loss_pct == 25 and .secondary.loss_pct == 25 and .tertiary.loss_pct == 25)' \
            "$tmp/decimal-locale/history.jsonl" >/dev/null || fail 'decimal-locale JSONL or throughput'
        jq -se 'length == 2 and all(.[]; .ping.primary_ms == [12] and
            .ping.secondary_ms == [12] and .ping.tertiary_ms == [12] and
            (.cpu.cores | type) == "array")' "$tmp/decimal-locale"/performance/*.json >/dev/null ||
            fail 'decimal-locale performance sidecars'
        pass "decimal-comma parent locale ($decimal_locale): idle-only and concurrent CSV, JSONL, throughput and sidecars"
    else
        echo 'SKIP: no decimal-comma locale honored by the selected awk'
    fi
    # Explicit UCI opt-out must suppress the baseline at runtime, not only in --check.
    MOCK_BASELINE=0 run -c 1 --silent --export --export-format all --export-dir "$tmp/baseline-opt-out"
    reject_text 'Starting idle latency test|Bufferbloat Analysis'
    jq -se 'length == 1 and .[0].phase == "concurrent"' "$tmp/baseline-opt-out/history.jsonl" >/dev/null || fail 'auto_baseline=0 did not suppress baseline phase'
    printf '%s\n' "config speedtest 'general'" "    option iperf_port '5208'" "    option iperf_fallback_range '5208-5209'" >"$PXS_CONFIG_FILE"
    cp "$PXS_CONFIG_FILE" "$tmp/config-before-configured-port"
    : >"$IPERF_MARKER"
    MOCK_PORT=5208 MOCK_RANGE=5208-5209 MOCK_IPERF=ports-busy MOCK_BUSY_PORTS=5208
    run -c 1 --silent --no-idle --no-export
    [ "$(cat "$IPERF_MARKER")" = "$(printf '5208 concurrent\n5209 concurrent')" ] || fail 'configured port was not the first attempt'
    cmp -s "$tmp/config-before-configured-port" "$PXS_CONFIG_FILE" || fail 'configured-port fallback changed UCI file'
    assert_text 'Configured Port[[:space:]]*: 5208'
    assert_text 'Effective Port[[:space:]]*: 5209'
    count=$(grep -cF '[ Test Configuration ]' "$tmp/output" || :)
    [ "$count" -eq 2 ] || fail 'configuration repeated during port retries'
    MOCK_PORT= MOCK_RANGE= MOCK_BUSY_PORTS=
    MOCK_IPERF=busy
    run -c 1 -i 1 --silent --iperf-port 5201 --iperf-port-range 5201-5202 --export --export-format all --export-dir "$tmp/baseline-fallback"
    jq -se 'length == 2 and .[0].phase == "idle" and .[0].seconds == 1 and .[1].phase == "concurrent" and (.[1].server | endswith(":5202")) and .[0].run_id == .[1].run_id' "$tmp/baseline-fallback/history.jsonl" >/dev/null || fail 'baseline not retained across fallback'
    assert_text 'Idle baseline captured'
    reject_text 'Idle Test complete - Results displayed above'
    MOCK_IPERF=ok
    MOCK_NO_PING=1 run -c 1 -i 1 --silent --no-export
    assert_text 'Avg:.*N/A -> N/A ms.*delta N/A'
    pass 'automatic baseline, duration separation, export linkage, fallback and missing replies'
    : >"$IPERF_MARKER"
    MOCK_IPERF=busy
    : >"$LOGGER_MARKER"
    cp "$PXS_CONFIG_FILE" "$tmp/config-before-fallback"
    run -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5202 --export --export-format all --export-dir "$tmp/fallback"
    [ "$(cat "$IPERF_MARKER")" = "$(printf '5201 concurrent\n5202 concurrent')" ] || fail 'busy fallback order'
    cmp -s "$tmp/config-before-fallback" "$PXS_CONFIG_FILE" || fail 'fallback modified persistent configuration'
    assert_text 'server is busy running a test'
    reject_text 'LOGGER STDOUT|LOGGER STDERR'
    grep -Fq 'info|[pXs-Speedtest-v3] Starting Loaded Latency Test|' "$LOGGER_MARKER" || fail 'logger corrupted ordinary message text'
    grep -Fq 'log|[pXs-Speedtest-v3] iperf3 attempt 1/2' "$LOGGER_MARKER" || fail 'missing first port log'
    grep -Fq 'log|[pXs-Speedtest-v3] Retrying after unavailable port 5201' "$LOGGER_MARKER" || fail 'missing retry log'
    grep -Eq 'log\|\[pXs-Speedtest-v3\] Run [0-9]+-[0-9]+ completed successfully' "$LOGGER_MARKER" || fail 'missing completion log or malformed run ID'
    assert_text 'Port 5201 unavailable: the server is busy running a test'
    assert_text 'Protocol[[:space:]]*: IPv4'
    assert_text 'Mode[[:space:]]*: Concurrent'
    assert_text 'Configured Port[[:space:]]*: 5201'
    assert_text 'Effective Port[[:space:]]*: 5202'
    assert_text 'Selected Server[[:space:]]*: speedtest\.nyc1\.us\.leaseweb\.net'
    assert_text 'Connection established on speedtest\.nyc1\.us\.leaseweb\.net:5202'
    assert_text 'Test Duration[[:space:]]*: 1 second\(s\)'
    assert_text 'Test Streams[[:space:]]*: 4 per direction'
    assert_text 'Results exported to .*fallback'
    reject_text 'Effective Port[[:space:]]*: 5201'
    reject_text 'Test Server:|Protocol: \(IPv|Ping targets:|Download and upload tests are|Using \([0-9]+\) transmit connections|iperf3 port [0-9]+ \(attempt|Starting bidirectional speed test|Starting sequential download/upload'
    for heading in 'Throughput' 'Loaded Latency Results (Bidirectional)' 'Loaded CPU Load (Bidirectional)' 'QoS Autorate Results'; do
        count=$(grep -cF "[ $heading ]" "$tmp/output" || :)
        [ "$count" -eq 1 ] || fail "expected one successful $heading report, got $count"
    done
    reject_text 'No valid throughput result|Discarding failed concurrent measurement'
    jq -e '.phase == "concurrent" and (.server | endswith(":5202"))' "$tmp/fallback/history.jsonl" >/dev/null || fail 'fallback export'
    jq -e '.iperf_port == 5202 and .autorate.observation_count >= 1 and (.autorate.samples|length) == .autorate.observation_count' "$tmp/fallback"/performance/*.json >/dev/null || fail 'fallback autorate performance export'
    [ "$(wc -l <"$tmp/fallback/history.jsonl")" -eq 1 ] || fail 'partial fallback history leaked'
    : >"$IPERF_MARKER"
    MOCK_IPERF=refused run -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5202 --no-export
    [ "$(cat "$IPERF_MARKER")" = "$(printf '5201 concurrent\n5202 concurrent')" ] || fail 'connection-refused fallback order'
    assert_text 'Port 5201 unavailable: .*Connection refused'
    assert_text 'Effective Port[[:space:]]*: 5202'
    PXS_RESULTS_DIR="$tmp/results-not-a-directory"
    printf 'blocker\n' >"$PXS_RESULTS_DIR"
    export PXS_RESULTS_DIR
    MOCK_IPERF=ok
    expect_status 1 -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5201 --export
    assert_text 'Effective Port[[:space:]]*: 5201'
    assert_text 'Result publication failed'
    rm -f "$PXS_RESULTS_DIR"
    PXS_RESULTS_DIR="$tmp/default-results"
    export PXS_RESULTS_DIR
    : >"$IPERF_MARKER"
    MOCK_IPERF=ports-busy MOCK_BUSY_PORTS='5201 5202'
    run -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5203 --no-export
    [ "$(cat "$IPERF_MARKER")" = "$(printf '5201 concurrent\n5202 concurrent\n5203 concurrent')" ] || fail 'multiple fallback attempts'
    assert_text 'Trying fallback port 5202'
    assert_text 'Trying fallback port 5203'
    assert_text 'Configured Port[[:space:]]*: 5201'
    assert_text 'Effective Port[[:space:]]*: 5203'
    reject_text 'Effective Port[[:space:]]*: 5201|Effective Port[[:space:]]*: 5202'
    MOCK_IPERF=ports-busy MOCK_BUSY_PORTS='5201 5202'
    : >"$IPERF_MARKER"
    expect_status 1 -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5202 --no-export
    [ "$(cat "$IPERF_MARKER")" = "$(printf '5201 concurrent\n5202 concurrent')" ] || fail 'all candidate ports were not attempted'
    assert_text 'No usable iperf3 endpoint after 2 attempts'
    assert_text 'Effective Port[[:space:]]*: Not established'
    assert_text 'server is busy running a test'
    MOCK_IPERF=ok
    MOCK_BUSY_PORTS=
    NO_COLOR=
    unset NO_COLOR
    run -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5202 --no-export --no-color
    if grep -F "$esc" "$tmp/output" >/dev/null; then fail '--no-color benchmark emitted ANSI'; fi
    assert_text 'Effective Port[[:space:]]*: 5201'
    [ ! -s "$CLEAR_MARKER" ] || fail 'noninteractive output cleared the terminal'
    NO_COLOR=1
    export NO_COLOR
    for failure in dns dns-errno network closed control-closed control-refused bare-refused disconnected generic-busy; do
        case "$failure" in
            dns) diagnostic='name or service not known' ;;
            dns-errno) diagnostic='unable to connect to server - server may have stopped running or use a different port, firewall issue, etc\.: Resource temporarily unavailable' ;;
            network) diagnostic='Network is unreachable' ;;
            closed) diagnostic='Connection closed by peer' ;;
            control-closed) diagnostic='control socket has closed unexpectedly' ;;
            control-refused) diagnostic='unable to receive control message.*Connection refused' ;;
            bare-refused) diagnostic='Connection refused' ;;
            disconnected) diagnostic='Socket not connected' ;;
            generic-busy) diagnostic='server is busy' ;;
        esac
        : >"$IPERF_MARKER"
        MOCK_IPERF="$failure" expect_status 1 -c 1 --silent --no-idle --host-fallback \
            --iperf-port 5201 --iperf-port-range 5201-5202 --export --export-format all --export-dir "$tmp/terminal-$failure"
        [ "$(cat "$IPERF_MARKER")" = '5201 concurrent' ] && [ ! -e "$tmp/terminal-$failure" ] ||
            fail "$failure failure retried or published"
        assert_text "$diagnostic"
        assert_text 'fallback stopped'
        reject_text '\[ (Throughput|Loaded Latency Results .*|Loaded CPU Load .*|QoS Autorate Results) \]'
    done
    pass 'explicit refusal and ACCESS_DENIED retry; DNS/network precedence and ambiguous failures stop fallback'

    : >"$HOST_MARKER"
    MOCK_IPERF=dns-errno-upload
    PXS_SPEEDPING_PHASE_FILE="$tmp/dns-errno-companion.jsonl" \
        expect_status 1 -s 1 -i 1 --silent --host-fallback --iperf-port 5201 --iperf-port-range 5201-5202 \
            --export --export-format all --export-dir "$tmp/dns-errno-staged"
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 download' 'speedtest.nyc1.us.leaseweb.net 5201 upload')" ] ||
        fail 'DNS errno failure advanced to another port or host'
    assert_text 'Staged idle result pending complete test success'
    assert_text 'Staged download result pending complete test success'
    assert_text 'Resource temporarily unavailable.*fallback stopped'
    [ ! -e "$tmp/dns-errno-staged" ] && [ ! -e "$tmp/dns-errno-companion.jsonl" ] ||
        fail 'DNS errno failure published staged results'
    pass 'observed iperf3 DNS errno diagnostic stops fallback and discards staged results'

    : >"$HOST_MARKER"
    MOCK_IPERF=sequential-failure
    PXS_SPEEDPING_PHASE_FILE="$tmp/sequential-companion.jsonl" \
        expect_status 1 -s 1 -i 1 --silent --host-fallback --iperf-port 5201 --iperf-port-range 5201-5202 \
            --export --export-format all --export-dir "$tmp/sequential"
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 download' 'speedtest.nyc1.us.leaseweb.net 5201 upload')" ] ||
        fail 'sequential reset retried a different endpoint'
    [ ! -e "$tmp/sequential" ] && [ ! -e "$tmp/sequential-companion.jsonl" ] ||
        fail 'partial sequential run published'
    assert_text 'Mode[[:space:]]*: Idle Latency & Sequential'
    assert_text 'Connection reset by peer.*fallback stopped'
    assert_text 'Last Attempt[[:space:]]*: speedtest\.nyc1\.us\.leaseweb\.net:5201'
    assert_text 'Effective Port[[:space:]]*: Not established'
    assert_text 'Idle baseline captured'
    assert_text 'Staged idle result pending complete test success'
    assert_text 'Staged download result pending complete test success'
    assert_text 'Download:[[:space:]]+25\.00 Mbps'
    reject_text 'Selected Server|Connection established|Upload:[[:space:]]+[0-9.]+ Mbps|Starting sequential download/upload|Download and upload tests are'
    [ "$(grep -cF '[ Throughput ]' "$tmp/output" || :)" -eq 1 ] || fail 'expected only the completed download report'
    pass 'sequential reset stops after partial upload without publishing any phase'
    MOCK_IPERF=host-busy
    MOCK_HOST_ENABLED=1
    # Case variants of the primary and alternate must not add attempts.
    # The uppercase alternate must still select the Nocix provider range.
    MOCK_HOSTS='SPEEDTEST.NYC1.US.LEASEWEB.NET SPEEDTEST.NOCIX.NET speedtest.nocix.net'
    : >"$HOST_MARKER"
    run -c 1 --silent --no-idle --iperf-port 5208 --iperf-port-range 5208-5209 --export --export-format all --export-dir "$tmp/host-fallback"
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5208 concurrent' 'speedtest.nyc1.us.leaseweb.net 5209 concurrent' 'speedtest.nocix.net 5201 concurrent')" ] || fail 'host fallback order/provider port'
    jq -e '.phase == "concurrent" and .server == "iperf3:speedtest.nocix.net:5201"' "$tmp/host-fallback/history.jsonl" >/dev/null || fail 'actual alternate server export'
    assert_text 'Selected Server[[:space:]]*: speedtest\.nocix\.net'
    assert_text 'Effective Port[[:space:]]*: 5201'
    assert_text 'Connection established on speedtest\.nocix\.net:5201'
    reject_text 'Selected Server[[:space:]]*: speedtest\.nyc1\.us\.leaseweb\.net'
    [ "$(grep -Ec '^[[:space:]]*Selected Server[[:space:]]*:' "$tmp/output" || :)" -eq 1 ] ||
        fail 'expected one resolved selected-server field'
    [ "$(wc -l <"$tmp/host-fallback/history.jsonl")" -eq 1 ] || fail 'failed host history leaked'
    : >"$HOST_MARKER"
    expect_status 1 -c 1 --silent --no-idle --no-port-fallback --no-export
    [ "$(wc -l <"$HOST_MARKER")" -eq 1 ] || fail 'port fallback disabled but host retried'
    : >"$HOST_MARKER"
    expect_status 1 -c 1 --silent --no-idle --no-host-fallback --iperf-port-range 5201-5202 --no-export
    [ "$(wc -l <"$HOST_MARKER")" -eq 2 ] || fail 'host fallback disabled but host retried'
    : >"$HOST_MARKER"
    MOCK_IPERF=dns
    expect_status 1 -c 1 --silent --no-idle --host-fallback --no-export
    [ "$(wc -l <"$HOST_MARKER")" -eq 1 ] || fail 'DNS failure advanced to alternate'
    : >"$HOST_MARKER"
    MOCK_IPERF=host-sequential
    PXS_SPEEDPING_PHASE_FILE="$tmp/host-sequential-companion.jsonl" \
        run -s 1 -i 1 --silent --iperf-port 5201 --iperf-port-range 5201-5201 --export --export-format all --export-dir "$tmp/host-sequential"
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 download' 'speedtest.nyc1.us.leaseweb.net 5201 upload' 'speedtest.nocix.net 5201 download' 'speedtest.nocix.net 5201 upload')" ] || fail 'sequential host fallback must repeat both directions'
    jq -se 'length == 3 and .[0].phase == "idle" and
        .[1].phase == "download" and .[1].download_mbps == 200 and
        .[2].phase == "upload" and .[2].upload_mbps == 25 and
        all(.[1:][]; .server == "iperf3:speedtest.nocix.net:5201")' \
        "$tmp/host-sequential/history.jsonl" >/dev/null || fail 'mixed-host sequential history'
    cmp -s "$tmp/host-sequential/history.jsonl" "$tmp/host-sequential-companion.jsonl" ||
        fail 'mixed-host sequential companion output'
    awk -F, 'NR==2 && $7!="idle" {exit 1}
        NR>=3 && $8!="iperf3:speedtest.nocix.net:5201" {exit 1}
        NR==3 && ($7!="download" || $14!=200) {exit 1}
        NR==4 && ($7!="upload" || $15!=25) {exit 1}
        END {if (NR!=4) exit 1}' "$tmp/host-sequential/history.csv" || fail 'mixed-host sequential CSV'
    count=$(grep -cF '[ Throughput ]' "$tmp/output" || :)
    [ "$count" -eq 2 ] || fail 'fallback report contains stale sequential throughput'
    [ "$(grep -Ec 'Download:[[:space:]]+200\.00 Mbps' "$tmp/output" || :)" -eq 1 ] ||
        fail 'successful endpoint download is missing or duplicated'
    reject_text 'Download:[[:space:]]+100\.00 Mbps'
    [ "$(grep -cF 'Starting idle latency test' "$tmp/output" || :)" -eq 1 ] ||
        fail 'idle baseline was repeated during sequential fallback'
    : >"$HOST_MARKER"
    MOCK_IPERF=host-sequential
    run -s 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5201 --no-export
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 download' 'speedtest.nyc1.us.leaseweb.net 5201 upload' 'speedtest.nocix.net 5201 download' 'speedtest.nocix.net 5201 upload')" ] || fail 'no-export sequential host fallback'
    count=$(grep -cF '[ Throughput ]' "$tmp/output" || :)
    [ "$count" -eq 2 ] || fail 'no-export fallback report contains stale throughput'
    [ "$(grep -Ec 'Download:[[:space:]]+200\.00 Mbps' "$tmp/output" || :)" -eq 1 ] ||
        fail 'no-export successful endpoint download is missing or duplicated'
    reject_text 'Download:[[:space:]]+100\.00 Mbps'
    PXS_TEST_REAL_MKDIR=$(invoke -c 'command -v mkdir') || fail 'mkdir unavailable'
    PXS_TEST_MKDIR_MARKER="$tmp/stage-mkdir-count"
    export PXS_TEST_REAL_MKDIR PXS_TEST_MKDIR_MARKER
    cat >"$tmp/bin/mkdir" <<'MOCK'
#!/bin/sh
if [ "${MOCK_FAIL_STAGED_PERFORMANCE_MKDIR:-0}" = 1 ]; then
    case "$*" in
        *pxs-speedtest-stage.*/performance*)
            count=$(cat "$PXS_TEST_MKDIR_MARKER" 2>/dev/null || printf '0')
            count=$((count + 1))
            printf '%s\n' "$count" >"$PXS_TEST_MKDIR_MARKER"
            [ "$count" -ne "${MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT:-2}" ] || exit 1
            ;;
    esac
fi
exec "$PXS_TEST_REAL_MKDIR" "$@"
MOCK
    chmod +x "$tmp/bin/mkdir"
    MOCK_IPERF=ok
    MOCK_FAIL_STAGED_PERFORMANCE_MKDIR=1
    MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT=1
    export MOCK_FAIL_STAGED_PERFORMANCE_MKDIR MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT
    : >"$PXS_TEST_MKDIR_MARKER"
    : >"$IPERF_MARKER"
    expect_status 1 -c 1 -i 1 --silent --iperf-port 5201 --iperf-port-range 5201-5201 --export --export-dir "$tmp/idle-stage-failure"
    [ "$(cat "$PXS_TEST_MKDIR_MARKER")" -eq 1 ] || fail 'idle stage failure fixture did not fail first'
    [ ! -s "$IPERF_MARKER" ] || fail 'throughput started after failed idle staging'
    sed -n '/\[ Final Test Report \]/,$p' "$tmp/output" >"$tmp/idle-stage-final"
    grep -Eq 'Configured Server[[:space:]]*: speedtest\.nyc1\.us\.leaseweb\.net' "$tmp/idle-stage-final" ||
        fail 'pre-endpoint failure did not retain the configured server label'
    grep -Eq 'Effective Port[[:space:]]*: Not established' "$tmp/idle-stage-final" ||
        fail 'pre-endpoint failure reported an effective port'
    if grep -Eq 'Last Attempt|Selected Server' "$tmp/idle-stage-final"; then
        fail 'pre-endpoint failure invented a selected or attempted endpoint'
    fi
    unset MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT
    MOCK_IPERF=host-sequential
    MOCK_FAIL_STAGED_PERFORMANCE_MKDIR=1
    MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT=2
    export MOCK_FAIL_STAGED_PERFORMANCE_MKDIR
    export MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT
    : >"$PXS_TEST_MKDIR_MARKER"
    : >"$HOST_MARKER"
    expect_status 1 -s 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5201 --export --export-dir "$tmp/host-sequential-stage-failure"
    [ "$(cat "$PXS_TEST_MKDIR_MARKER")" -eq 2 ] || fail 'staging failure did not occur on the second host'
    sed -n '/\[ Final Test Report \]/,$p' "$tmp/output" >"$tmp/sequential-stage-final"
    grep -Fq 'Failed to stage result' "$tmp/sequential-stage-final" || fail 'staging failure missing from final report'
    grep -Eq 'Last Attempt[[:space:]]*: speedtest\.nocix\.net:5201' "$tmp/sequential-stage-final" ||
        fail 'partial result attributed to the wrong endpoint'
    grep -Eq 'Download:[[:space:]]+200\.00 Mbps' "$tmp/sequential-stage-final" ||
        fail 'last endpoint download missing from partial report'
    grep -Eq 'Effective Port[[:space:]]*: Not established' "$tmp/sequential-stage-final" ||
        fail 'incomplete endpoint reported as effective'
    if grep -q 'Selected Server' "$tmp/sequential-stage-final"; then
        fail 'incomplete endpoint presented as selected'
    fi
    if grep -Fq 'server is busy running a test' "$tmp/sequential-stage-final"; then
        fail 'stale first-host failure replaced the current staging failure'
    fi
    unset MOCK_FAIL_STAGED_PERFORMANCE_MKDIR MOCK_FAIL_STAGED_PERFORMANCE_MKDIR_AT
    rm -f "$tmp/bin/mkdir"
    : >"$HOST_MARKER"
    MOCK_IPERF=host-alternate-upload-busy
    MOCK_HOSTS='speedtest.nyc1.us.leaseweb.net speedtest.alternate.test'
    expect_status 1 -s 1 --silent --no-idle --iperf-port-range 5201-5201 --iperf-port 5201 --no-export
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 download' 'speedtest.nyc1.us.leaseweb.net 5201 upload' 'speedtest.alternate.test 5201 download' 'speedtest.alternate.test 5201 upload')" ] ||
        fail 'alternate upload failure endpoint sequence'
    sed -n '/\[ Final Test Report \]/,$p' "$tmp/output" >"$tmp/alternate-upload-final"
    grep -Eq 'Last Attempt[[:space:]]*: speedtest\.alternate\.test:5201' "$tmp/alternate-upload-final" ||
        fail 'alternate upload failure attributed to the wrong endpoint'
    grep -Eq 'Download:[[:space:]]+200\.00 Mbps' "$tmp/alternate-upload-final" ||
        fail 'alternate upload failure omitted its download'
    grep -Eq 'Effective Port[[:space:]]*: Not established' "$tmp/alternate-upload-final" ||
        fail 'alternate upload failure reported an effective port'
    if grep -q 'Selected Server' "$tmp/alternate-upload-final"; then
        fail 'failed alternate upload presented its endpoint as selected'
    fi
    MOCK_HOSTS='SPEEDTEST.NYC1.US.LEASEWEB.NET SPEEDTEST.NOCIX.NET speedtest.nocix.net'
    : >"$HOST_MARKER"
    MOCK_IPERF=all-busy
    expect_status 1 -c 1 --silent --no-idle --iperf-port-range 5201-5201 --export --export-dir "$tmp/all-hosts-busy"
    [ "$(wc -l <"$HOST_MARKER")" -eq 6 ] && [ ! -e "$tmp/all-hosts-busy" ] || fail 'bounded/deduplicated host exhaustion'
    # Hex case is insignificant, but zone IDs remain case-sensitive.
    MOCK_HOSTS='FE80::1%wan fe80::1%wan fe80::1%WAN 2001:DB8::1 2001:db8::1'
    : >"$HOST_MARKER"
    expect_status 1 -6 -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5201 --no-export
    [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 concurrent' 'FE80::1%wan 5201 concurrent' 'fe80::1%WAN 5201 concurrent' '2001:DB8::1 5201 concurrent')" ] || fail 'IPv6 case deduplication or zone identity'
    # Scoped IPv6 fallbacks must retain the exact endpoint in both histories.
    MOCK_IPERF=host-busy
    for scope in wan LAN; do
        MOCK_HOSTS="FE80::1%$scope"
        : >"$HOST_MARKER"
        run -6 -c 1 --silent --no-idle --iperf-port 5201 --iperf-port-range 5201-5201 --ping "fe80::2%$scope" --export --export-format all --export-dir "$tmp/scoped-$scope"
        [ "$(cat "$HOST_MARKER")" = "$(printf '%s\n' 'speedtest.nyc1.us.leaseweb.net 5201 concurrent' "FE80::1%$scope 5201 concurrent")" ] || fail 'scoped host fallback attempt'
        jq -e --arg server "iperf3:FE80::1%$scope:5201" --arg ping "fe80::2%$scope" '.phase == "concurrent" and .server == $server and .primary_host == $ping' "$tmp/scoped-$scope/history.jsonl" >/dev/null || fail 'scoped IPv6 JSONL identity'
        awk -F, -v server="iperf3:FE80::1%$scope:5201" -v ping="fe80::2%$scope" 'NR==2 {if ($8!=server || $9!=ping) exit 1} END {if (NR!=2) exit 1}' "$tmp/scoped-$scope/history.csv" || fail 'scoped IPv6 CSV identity'
    done
    pass 'scoped IPv6 fallback and reflector identity in CSV and JSONL'
    MOCK_HOSTS='bad*host'
    expect_status 2 --check
    unset MOCK_HOSTS MOCK_HOST_ENABLED

    PXS_TEST_REAL_MKTEMP=$(invoke -c 'command -v mktemp') || fail 'mktemp unavailable'
    export PXS_TEST_REAL_MKTEMP
    cat >"$tmp/bin/mktemp" <<'MOCK'
#!/bin/sh
case "${1:-}" in
    /tmp/pxs-speedtest-report.*)
        if [ -n "${MOCK_REPORT_FILE:-}" ]; then
            printf '%s\n' "$MOCK_REPORT_FILE"
            exit 0
        fi
        ;;
    /tmp/pxs-speedtest-loaded.*)
        if [ -n "${MOCK_LOADED_REPORT_FILE:-}" ]; then
            printf '%s\n' "$MOCK_LOADED_REPORT_FILE"
            exit 0
        fi
        ;;
esac
exec "$PXS_TEST_REAL_MKTEMP" "$@"
MOCK
    chmod +x "$tmp/bin/mktemp"
    ln -s /dev/full "$tmp/idle-report-full" || fail 'cannot create idle report failure fixture'
    ln -s /dev/full "$tmp/loaded-report-full" || fail 'cannot create loaded report failure fixture'
    MOCK_IPERF=ok
    MOCK_AUTORATE=0
    MOCK_REPORT_FILE="$tmp/idle-report-full"
    MOCK_LOADED_REPORT_FILE=
    export MOCK_REPORT_FILE MOCK_LOADED_REPORT_FILE
    : >"$IPERF_MARKER"
    expect_status 1 -c 1 -i 1 --silent --no-export --iperf-port 5201 --iperf-port-range 5201-5201
    assert_text 'Failed to buffer idle report'
    reject_text '\[PASS\] Connection established'
    [ ! -s "$IPERF_MARKER" ] || fail 'throughput ran after idle report buffering failed'
    [ ! -L "$tmp/idle-report-full" ] || fail 'idle report failure fixture was not cleaned up'

    MOCK_REPORT_FILE=
    MOCK_LOADED_REPORT_FILE="$tmp/loaded-report-full"
    expect_status 1 -c 1 --silent --no-idle --no-export --iperf-port 5201 --iperf-port-range 5201-5201
    assert_text 'Failed to buffer loaded test report'
    reject_text '\[PASS\] Connection established'
    reject_text 'Test completed successfully'
    [ ! -L "$tmp/loaded-report-full" ] || fail 'loaded report failure fixture was not cleaned up'
    rm -f "$tmp/bin/mktemp"
    MOCK_AUTORATE=1
    MOCK_REPORT_FILE=
    MOCK_LOADED_REPORT_FILE=
    pass 'idle and loaded report-writer failures are fatal with Autorate disabled'

    MOCK_IPERF=ok
    pass 'configured host fallback, provider range, disable flags, DNS stop, sequential integrity and bounded exhaustion'
else
    echo 'SKIP: jq unavailable; throughput fixture tests not run'
fi
[ ! -e "$APK_MARKER" ] && [ ! -e "$SERVICE_MARKER" ] && [ ! -e "$AUTO_MARKER" ] || fail 'unexpected package/service mutation'
pass 'no package installation or service changes'
# Never expose an installed logger when the fixture removes its own copy.
logger_cases() (
    tools="$tmp/log-tools"
    mkdir "$tools"
    for tool in ash bash busybox sh awk basename cat chmod cmp cp cut date dirname find grep head jq mkdir mktemp mv rm sed sleep sort tail tr wc; do
        # shellcheck disable=SC2016 # $1 is expanded inside the child shell by invoke.
        path=$(invoke -c 'command -v "$1"' smoke "$tool") || continue
        case "$path" in /*) ln -s "$path" "$tools/$tool" ;; esac
    done
    for tool in uci ping iperf3 tc apk pxs-autospeed; do
        ln -s "$tmp/bin/$tool" "$tools/$tool"
    done
    PATH="$tools"
    export PATH
    export MOCK_LOGGER_STATUS MOCK_IPERF
    for state in working missing nonexec failed; do
        rm -f "$tools/pxs-logger" "$LOGGER_MARKER"
        MOCK_LOGGER_STATUS=0
        case "$state" in
            missing) ;;
            nonexec) cp "$tmp/bin/pxs-logger" "$tools/pxs-logger"; chmod 600 "$tools/pxs-logger" ;;
            *) cp "$tmp/bin/pxs-logger" "$tools/pxs-logger"; chmod 700 "$tools/pxs-logger" ;;
        esac
        [ "$state" != failed ] || MOCK_LOGGER_STATUS=9
        # shellcheck disable=SC2016 # Variables are deliberately expanded in the child shell.
        invoke -c '
            for tool in uci ping iperf3 tc apk pxs-autospeed; do
                [ "$(command -v "$tool")" = "$1/$tool" ] || exit 1
            done
            path=$(command -v pxs-logger) || path=""
            case "$2" in
                missing|nonexec) [ ! -x "$1/pxs-logger" ] && { [ -z "$path" ] || [ "$path" = "$1/pxs-logger" ]; } ;;
                *) [ "$path" = "$1/pxs-logger" ] ;;
            esac
        ' smoke "$tools" "$state" || fail "unsafe logging fixture: $state"
        invoke "$SCRIPT" --version >"$tmp/output" 2>"$tmp/err" || fail "$state version"
        [ ! -s "$tmp/err" ] && [ ! -e "$LOGGER_MARKER" ] || fail "$state version logged"
        if [ "$state" = missing ]; then
            invoke "$SCRIPT" --check -c --no-export >"$tmp/output" 2>"$tmp/err" || fail 'standalone check'
            assert_text 'PXS-LOGGER.*stderr fallback'
            [ ! -s "$tmp/err" ] || fail 'standalone check logged'
        fi
        actual=0
        invoke "$SCRIPT" --iperf-port 65536 >"$tmp/output" 2>"$tmp/err" || actual=$?
        [ "$actual" -eq 2 ] || fail "$state validation status"
        reject_text 'LOGGER STD|\[pXs-Speedtest-v3\]'
        if [ "$state" = working ]; then
            grep -Fq 'error|[pXs-Speedtest-v3] iperf3 port must be' "$LOGGER_MARKER" || fail 'central diagnostic missing'
            if grep -Fq '[pXs-Speedtest-v3]' "$tmp/err"; then fail 'unexpected fallback'; fi
        else
            grep -Fqx '[pXs-Speedtest-v3] [error] iperf3 port must be between 1 and 65535' "$tmp/err" || fail "$state fallback diagnostic"
        fi
        case "$state" in
            missing|nonexec) [ ! -e "$LOGGER_MARKER" ] || fail "$state logger ran" ;;
            failed) [ -s "$LOGGER_MARKER" ] || fail 'failed logger was never called' ;;
        esac
        if command -v jq >/dev/null 2>&1; then
            target="$tmp/log-$state"
            MOCK_IPERF=ok
            PXS_SPEEDPING_PHASE_FILE="$tmp/phase-$state"
            invoke "$SCRIPT" -c 1 --silent --no-idle --export --export-format all --export-dir "$target" >"$tmp/output" 2>"$tmp/err" || fail "$state benchmark"
            assert_text '\[ Throughput \]'
            reject_text 'LOGGER STD|\[pXs-Speedtest-v3\]'
            if grep -Eq 'LOGGER STD' "$tmp/err"; then fail "$state logger noise"; fi
            case "$state" in
                missing|nonexec) assert_text 'PXS-LOGGER.*stderr fallback' ;;
                *) assert_text 'PXS-LOGGER.*Installed' ;;
            esac
            if [ "$state" = working ]; then
                grep -Eq '^log\|.* completed successfully' "$LOGGER_MARKER" || fail 'missing central completion'
                if grep -Fq '[pXs-Speedtest-v3]' "$tmp/err"; then fail 'working logger also fell back'; fi
            else
                grep -Eq '^\[pXs-Speedtest-v3\] \[log\] Run .* completed successfully$' "$tmp/err" || fail "$state completion log"
            fi
            jq -se 'length == 1 and .[0].phase == "concurrent" and .[0].download_mbps == 750 and .[0].upload_mbps == 25 and .[0].status == "ok"' "$target/history.jsonl" >/dev/null || fail "$state history"
            cmp -s "$target/history.jsonl" "$PXS_SPEEDPING_PHASE_FILE" || fail "$state companion"
            jq -e '.phase == "concurrent" and .backend == "iperf3"' "$target"/performance/*.json >/dev/null || fail "$state dashboard"
            awk -F, 'NF!=41 || (NR==2 && ($7!="concurrent" || $14!=750 || $15!=25)) {exit 1} END {if(NR!=2)exit 1}' "$target/history.csv" || fail "$state CSV"
            MOCK_IPERF=dns
            actual=0
            invoke "$SCRIPT" -c 1 --silent --no-idle --no-export >"$tmp/output" 2>"$tmp/err" || actual=$?
            [ "$actual" -eq 1 ] || fail "$state backend failure status"
        fi
        pass "logger $state: routing, clean output and exit status"
    done
)
logger_cases

# Installer migration and read-only diff use isolated paths and mocked UCI.
# Reject nonportable ln options even on a GNU host, then delegate the link.
PXS_TEST_REAL_LN=$(invoke -c 'command -v ln') || fail 'ln unavailable'
export PXS_TEST_REAL_LN
cat >"$tmp/bin/ln" <<'MOCK'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = -- ] || exit 2
case "$3" in */) : ;; *) exit 2 ;; esac
if [ "${MOCK_LN_TARGET_DIRECTORY:-0}" = 1 ]; then
    mkdir -- "${3}pxs_speedtestv3" || exit 1
fi
exec "$PXS_TEST_REAL_LN" "$@"
MOCK
chmod +x "$tmp/bin/ln"
mkdir "$tmp/install-config" "$tmp/install-bin"
PXS_APP_BIN_DIR="$tmp/install-bin"
PXS_SPEEDTEST_CONFIG_DIR="$tmp/install-config"
PXS_SPEEDTEST_LEGACY_CONFIG="$tmp/old-config"
export PXS_APP_BIN_DIR PXS_SPEEDTEST_CONFIG_DIR PXS_SPEEDTEST_LEGACY_CONFIG
printf '%s\n' "config speedtest 'general'" "    option iperf_port '5208'" >"$PXS_SPEEDTEST_LEGACY_CONFIG"
sh "$ROOT/install.sh" --check >"$tmp/output" 2>&1 || fail 'installer check'
[ ! -e "$PXS_SPEEDTEST_CONFIG_DIR/pxs_speedtestv3" ] || fail 'check wrote configuration'
sh "$ROOT/install.sh" --diff >"$tmp/output" 2>&1 || fail 'missing executable diff'
assert_text 'Not installed'
sh "$ROOT/install.sh" --install >"$tmp/output" 2>&1 || fail 'migration install'
cmp -s "$PXS_SPEEDTEST_LEGACY_CONFIG" "$PXS_SPEEDTEST_CONFIG_DIR/pxs_speedtestv3" || fail 'legacy configuration not preserved'
sh "$ROOT/install.sh" --diff >"$tmp/output" 2>&1 || fail 'identical executable diff'
assert_text 'No differences'
printf '# local setting\n' >>"$PXS_SPEEDTEST_CONFIG_DIR/pxs_speedtestv3"
cp "$PXS_SPEEDTEST_CONFIG_DIR/pxs_speedtestv3" "$tmp/config-expected"
printf '# changed executable\n' >>"$PXS_APP_BIN_DIR/pxs-speedtest-v3"
if command -v diff >/dev/null 2>&1 || command -v busybox >/dev/null 2>&1; then
    sh "$ROOT/install.sh" --diff >"$tmp/output" 2>&1 || fail 'changed executable diff'
    assert_text '^-[#] changed executable'
fi
sh "$ROOT/install.sh" --install >"$tmp/output" 2>&1 || fail 'repeat install'
cmp -s "$tmp/config-expected" "$PXS_SPEEDTEST_CONFIG_DIR/pxs_speedtestv3" || fail 'existing configuration overwritten'
[ -f "$PXS_SPEEDTEST_LEGACY_CONFIG" ] || fail 'legacy file removed'
PXS_SPEEDTEST_CONFIG_DIR="$tmp/fresh-config" PXS_SPEEDTEST_LEGACY_CONFIG="$tmp/nonexistent" sh "$ROOT/install.sh" --install >"$tmp/output" 2>&1 || fail 'fresh config install'
cmp -s "$ROOT/config/pxs_speedtestv3" "$tmp/fresh-config/pxs_speedtestv3" || fail 'fresh config differs'
# Simulate a directory appearing between the final existence check and ln.
# Some shells resolve an ln applet before PATH mocks; do not report a false
# pass unless this installer shell will actually execute the mock.
if ! invoke -c '[ "$(command -v ln)" = "$1/ln" ]' smoke "$tmp/bin"; then
    echo 'SKIP: directory race fixture requires PATH-mock resolution'
else
    MOCK_LN_TARGET_DIRECTORY=1 PXS_SPEEDTEST_CONFIG_DIR="$tmp/race-config" PXS_SPEEDTEST_LEGACY_CONFIG="$tmp/nonexistent" invoke "$ROOT/install.sh" --install >"$tmp/output" 2>&1 && fail 'directory race accepted'
    [ -d "$tmp/race-config/pxs_speedtestv3" ] && [ ! -e "$tmp/race-config/pxs_speedtestv3/pxs_speedtestv3" ] || fail 'migration linked into unexpected directory'
fi
pass 'installer migration, fresh defaults, preservation, portable publish and read-only diff'
echo 'All executed v3 smoke checks passed.'
