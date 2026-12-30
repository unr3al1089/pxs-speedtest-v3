#!/bin/sh
# pxs-speedtest-v3 installer for OpenWrt / BusyBox ash.
# Install the executable and seed the native UCI configuration if absent.
# Never overwrite existing configuration, run tests, reload services or
# modify QoS, cron, dashboards, measurement history or login settings.
set -eu
umask 077

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
SOURCE="$ROOT/pxs-speedtest-v3"
BIN_DIR=${PXS_APP_BIN_DIR:-/root/pxsnet/bin}
TARGET="$BIN_DIR/pxs-speedtest-v3"
CONFIG_DIR=${PXS_SPEEDTEST_CONFIG_DIR:-/etc/config}
CONFIG_TARGET="$CONFIG_DIR/pxs_speedtestv3"
CONFIG_SOURCE="$ROOT/config/pxs_speedtestv3"
LEGACY_CONFIG=${PXS_SPEEDTEST_LEGACY_CONFIG:-/root/pxsnet/configs/pxs-speedtest}
CONFIG_STAGE=''
STAGED=''
BACKUP=''

usage() {
    cat <<'HELP'
Usage: sh install.sh [--check|--status|--diff|--install|--help]
  --check     Read-only source and prerequisite validation (default).
  --status    Compare source and installed executable; no changes.
  --diff      Read-only unified executable diff.
  --install   Stage, verify and install with previous-version backup.
  --help      Show this help.

PXS_APP_BIN_DIR  Optional destination (default /root/pxsnet/bin).
PXS_SPEEDTEST_CONFIG_DIR  Native config directory (default /etc/config).
PXS_SPEEDTEST_LEGACY_CONFIG  Optional migration source.
Install copies the legacy configuration or template only if the new file
is absent; the old file remains for v2 and rollback. A custom executable
location skips config installation unless a config directory is explicit.
Does not install packages, modify login configuration, reload services,
or run the application. Existing different executables are preserved
as hidden .previous.* files for manual recovery.
HELP
}
fail() { printf '[pxs-speedtest-v3] ERROR: %s\n' "$*" >&2; exit 1; }
note() { printf '[pxs-speedtest-v3] %s\n' "$*"; }
cleanup() {
    [ -z "$STAGED" ] || rm -f -- "$STAGED"
    if [ -n "$CONFIG_STAGE" ]; then
        rm -f -- "$CONFIG_STAGE/pxs_speedtestv3"
        rmdir -- "$CONFIG_STAGE"
    fi
    # Keep BACKUP for recovery, including a failed rollback.
}
trap 'cleanup' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

check_syntax() {
    if command -v busybox >/dev/null 2>&1; then
        busybox ash -n "$1"
    else
        sh -n "$1"
    fi
}
check() {
    [ -f "$SOURCE" ] && [ ! -L "$SOURCE" ] ||
        fail 'Source missing or symlinked'
    [ -f "$CONFIG_SOURCE" ] && [ ! -L "$CONFIG_SOURCE" ] || fail 'Configuration template missing or symlinked'
    [ -n "$BIN_DIR" ] || fail 'Empty installation directory'
    for c in sh cp mv mktemp cmp chmod mkdir rm dirname ln rmdir; do
        command -v "$c" >/dev/null 2>&1 || fail "Missing command: $c"
    done
    check_syntax "$SOURCE" || fail 'Source shell syntax failed'
    check_syntax "$ROOT/install.sh" || fail 'Installer syntax failed'
    note 'Preflight passed; no files modified'
}
status() {
    [ -f "$SOURCE" ] && [ ! -L "$SOURCE" ] || {
        note "Source missing or invalid: $SOURCE"; return 1;
    }
    if [ -L "$TARGET" ]; then
        note "Unsafe symlink target: $TARGET"; return 1
    elif [ ! -e "$TARGET" ]; then
        note "Not installed: $TARGET"
    elif [ ! -f "$TARGET" ]; then
        note "Not a regular file: $TARGET"; return 1
    elif [ -x "$TARGET" ] && cmp -s "$SOURCE" "$TARGET"; then
        note "Installed and current: $TARGET"
    else
        note "Installed but different or not executable: $TARGET"
    fi
}
try_diff() {
    if preview=$("$@" 2>/dev/null); then return 0; else [ "$?" -eq 1 ]; fi
}
show_diff() {
    [ -f "$SOURCE" ] && [ ! -L "$SOURCE" ] || fail 'Source missing or symlinked'
    [ ! -L "$BIN_DIR" ] && [ ! -L "$TARGET" ] || fail 'Symlink destination refused'
    if [ ! -e "$TARGET" ]; then note "Not installed: $TARGET"; return 0; fi
    [ -f "$TARGET" ] || fail 'Existing destination is not a regular file'
    if cmp -s "$TARGET" "$SOURCE"; then
        if [ -x "$TARGET" ]; then note 'No differences; installed file is current.'
        else note 'File contents identical; installed file is not executable.'; fi
        return 0
    else
        [ "$?" -eq 1 ] || fail 'Unable to compare files'
    fi
    if command -v diff >/dev/null 2>&1 && try_diff diff -u -- "$TARGET" "$SOURCE"; then :
    elif command -v busybox >/dev/null 2>&1 && try_diff busybox diff -u -- "$TARGET" "$SOURCE"; then :
    else fail 'Files differ; unified diff unavailable (optional: apk add diffutils)'; fi
    if [ -t 1 ] && [ -z "${NO_COLOR+x}" ] && [ "${TERM:-dumb}" != dumb ]; then
        printf '%s\n' "$preview" | awk '
            /^--- |^\+\+\+ / {printf "\033[1;36m%s\033[0m\n",$0;next}
            /^@@/ {printf "\033[36m%s\033[0m\n",$0;next}
            /^-/ {printf "\033[31m%s\033[0m\n",$0;next}
            /^\+/ {printf "\033[32m%s\033[0m\n",$0;next}
            {print}'
    else
        printf '%s\n' "$preview"
    fi
}
install_config() {
    # Test/alternate binary installations never touch /etc/config implicitly.
    if [ "$BIN_DIR" != /root/pxsnet/bin ] && [ -z "${PXS_SPEEDTEST_CONFIG_DIR:-}" ]; then
        note 'Custom binary directory: skipping native configuration installation'
        return 0
    fi
    [ ! -L "$CONFIG_DIR" ] && [ ! -L "$CONFIG_TARGET" ] || fail 'Symlink configuration destination refused'
    if [ -e "$CONFIG_TARGET" ]; then
        [ -f "$CONFIG_TARGET" ] || fail 'Configuration target is not a regular file'
        note "Preserving existing configuration: $CONFIG_TARGET"
        return 0
    fi
    local local_config_source="$CONFIG_SOURCE"
    if [ -e "$LEGACY_CONFIG" ] || [ -L "$LEGACY_CONFIG" ]; then
        [ -f "$LEGACY_CONFIG" ] && [ ! -L "$LEGACY_CONFIG" ] || fail 'Unsafe legacy configuration'
        local_config_source="$LEGACY_CONFIG"
    fi
    command -v uci >/dev/null 2>&1 || fail 'UCI required to install configuration'
    mkdir -p -- "$CONFIG_DIR" || fail 'Cannot create configuration directory'
    CONFIG_STAGE=$(mktemp -d "$CONFIG_DIR/.pxs-speedtest-config.XXXXXXXX") || fail 'Cannot stage configuration'
    cp -- "$local_config_source" "$CONFIG_STAGE/pxs_speedtestv3" || fail 'Cannot copy configuration'
    chmod 600 "$CONFIG_STAGE/pxs_speedtestv3" || fail 'Cannot set configuration permissions'
    uci -c "$CONFIG_STAGE" show pxs_speedtestv3 >/dev/null || fail 'Invalid UCI configuration; original preserved'
    # Link into the parent directory by the staged file's matching basename.
    # No -T or -f: an existing target (including a directory) must not be replaced.
    [ ! -L "$CONFIG_DIR" ] && [ ! -e "$CONFIG_TARGET" ] && [ ! -L "$CONFIG_TARGET" ] || fail 'Configuration destination changed during staging'
    ln -- "$CONFIG_STAGE/pxs_speedtestv3" "$CONFIG_DIR/" || fail 'Cannot publish configuration without overwrite'
    if [ ! -f "$CONFIG_TARGET" ] || [ -L "$CONFIG_TARGET" ] ||
        ! cmp -s "$CONFIG_STAGE/pxs_speedtestv3" "$CONFIG_TARGET"; then
        fail 'Configuration verification failed'
    fi
    note "Installed native configuration: $CONFIG_TARGET (source: $local_config_source)"
}
install() {
    check
    [ ! -L "$BIN_DIR" ] || fail 'Symlink destination directory refused'
    [ ! -L "$TARGET" ] || fail 'Symlink destination file refused'
    [ ! -e "$BIN_DIR" ] || [ -d "$BIN_DIR" ] ||
        fail 'Destination path is not a directory'
    [ ! -e "$TARGET" ] || [ -f "$TARGET" ] ||
        fail 'Existing destination is not a regular file'
    mkdir -p -- "$BIN_DIR" || fail 'Could not create installation directory'
    install_config
    if [ -f "$TARGET" ] && [ -x "$TARGET" ] &&
        cmp -s "$SOURCE" "$TARGET"; then
        note "Already installed and identical: $TARGET"
        return 0
    fi
    STAGED=$(mktemp "$BIN_DIR/.pxs-speedtest-v3.new.XXXXXXXX") ||
        fail 'Could not create staging file'
    cp -- "$SOURCE" "$STAGED" || fail 'Could not copy source'
    chmod 755 "$STAGED" || fail 'Could not chmod staging file'
    check_syntax "$STAGED" || fail 'Staged shell syntax failed'
    cmp -s "$SOURCE" "$STAGED" || fail 'Staged copy differs from source'

    if [ -f "$TARGET" ]; then
        BACKUP=$(mktemp "$BIN_DIR/.pxs-speedtest-v3.previous.XXXXXXXX") ||
            fail 'Could not reserve previous-version backup'
        if ! cp -p -- "$TARGET" "$BACKUP"; then
            rm -f -- "$BACKUP"
            BACKUP=''
            fail 'Could not preserve previous version'
        fi
    fi
    mv -f -- "$STAGED" "$TARGET" || fail 'Could not activate staged file'
    STAGED=''
    if ! cmp -s "$SOURCE" "$TARGET" || [ ! -x "$TARGET" ] ||
        ! check_syntax "$TARGET"; then
        if [ -n "$BACKUP" ]; then
            if mv -f -- "$BACKUP" "$TARGET"; then
                BACKUP=''
                fail 'Post-install verification failed; previous version restored'
            else
                fail "ROLLBACK FAILED! Recovery backup preserved: $BACKUP"
            fi
        fi
        rm -f -- "$TARGET"
        fail 'Post-install verification failed; new executable removed'
    fi
    note "Installed and verified: $TARGET"
    [ -z "$BACKUP" ] || note "Previous version backup: $BACKUP"
}
[ "$#" -le 1 ] || { usage >&2; exit 2; }
case "${1:---check}" in
    --check) check ;;
    --status) status ;;
    --diff) show_diff ;;
    --install) install ;;
    --help|-h) usage ;;
    *) usage >&2; exit 2 ;;
esac
