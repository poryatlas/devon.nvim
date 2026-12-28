# Security Policy

## Version Information

For the [current release](https://github.com/poryatlas/devon.nvim/releases/latest)
or a development build from `main`, include the tag or exact commit and the
[Neovim version](README.md#readme-platforms) in your private report. If you
observed the issue on an older release, identify that release and mention
whether you could reproduce it on the current one.

## Reporting a Vulnerability

Open the repository's **Security** or **Security and quality** tab. If
**Report a vulnerability** is available, use it to send a private report.
Otherwise, ask the maintainers only how to contact them privately. Wait for
confirmation of a private channel before sharing any details. Keep all
report details out of public issues, pull requests and discussions.

Include enough information for maintainers to reproduce and assess the report.

- The affected platform.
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
