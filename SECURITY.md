# Security Policy

## Reporting a Vulnerability

Use the repository host's private vulnerability reporting for
`poryatlas/devon.nvim`. Open the repository's **Security** or
**Security and quality** tab and select **Report a vulnerability**. Share
vulnerability details in the private report.

Include enough information for maintainers to reproduce and assess the report.

- The affected `devon.nvim` version or commit, Neovim version, and platform.
- Clear reproduction steps, prerequisites, and minimal sanitized inputs.
- The expected behavior, observed behavior, and potential impact.
- The affected trust boundary, such as ANSI or control-character sanitization in
  logs and statusline output, statusline `%` escaping, borrowed-buffer isolation
  and cleanup, clipboard or register isolation in `yank()`, or confirmation and
  stale-preview guardrails.

## Sensitive Data in Issues and Diagnostics

Redact API and CLI tokens, private keys, and machine-local paths. Sanitize
captured terminal logs, `:checkhealth devon` output, private hostnames and
repository locations, and downstream client payloads. Use placeholders for
credentials and local paths in public diagnostics and private reports.
