# Contributing to pXs-Speedtest v3

Thank you for helping improve `pxs-speedtest-v3`!

## Development Requirements

- POSIX `sh` / BusyBox `ash` compatibility is required for `pxs-speedtest-v3`, `install.sh`, and `tests/smoke.sh`.
- Runtime dependencies on OpenWrt / embedded Linux include `iperf3`, `jq`, `awk`, and `coreutils-sleep` (required for fractional decimal sleep increments).

## Before Opening a Pull Request

1. Run syntax checks:
   ```sh
   busybox ash -n pxs-speedtest-v3
   busybox ash -n install.sh
   busybox ash -n tests/smoke.sh
   ```
2. Run the offline regression suite (no live network traffic required):
   ```sh
   sh tests/smoke.sh
   ```
3. Keep test fixtures hermetic and free of private hostnames, lab IPs, or personal paths.
4. For UI changes, verify both interactive color output and `--no-color` / non-interactive output.
