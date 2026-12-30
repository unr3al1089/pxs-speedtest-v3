# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in `pxs-speedtest-v3`, please do not open a public issue with exploit details.

Instead, report it privately via GitHub Security Advisories on the repository (`unr3al1089/pxs-speedtest-v3`). Include:
- Affected version or commit hash
- Target OS / OpenWrt release and BusyBox version
- Minimal reproduction steps (with sanitized logs and no real credentials or private hostnames)

## Scope Notes

- `pxs-speedtest-v3` does not install packages, modify firewall/QoS rules, or overwrite existing UCI configuration files automatically.
- Do not include real tokens, API keys, or private network details in issues, pull requests, or test fixtures.
