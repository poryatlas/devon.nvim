## Summary

<!-- Describe the change and the problem it addresses. -->

## Related Scope

- Relevant `docs/PRD.md`, `docs/DESIGN.md`, or `docs/ROADMAP.md` section
- Milestone or issue

## Verification

- [ ] Applicable automated checks passed (`sh -n`, link/anchor checks, secret scan, StyLua, or offline headless tests).
- [ ] `git diff --check` passed and the diff contains only intended changes.

Use one row per version and layer. Keep local and hosted results separate.
Preserve failures on retry. Record the command, date, OS, build source and
digest, expected and actual counts, exit status, and a shareable evidence link.
Use `unavailable` with a reason for missing evidence. Mark only inapplicable
combinations `N/A`.

- Local clean checkout, expected SHA, actual SHA before and after
- Pull request base SHA, head SHA, checked-out SHA per job and run link
- After merge, push before/after SHAs, checked-out SHA per job and run link
- Delivery record in the PR discussion after matching local and hosted checks

Stage A keeps the 0.11.0 floor and the 0.11.x / 0.12.x support lines.
Qualify 0.11.0, 0.12.0, 0.12.6, 0.12.7 and 0.13.0. Retest a changed delivery SHA.

| Verification layer | Version and revision | Command and evidence | Result | Notes or reason |
| --- | --- | --- | --- | --- |
| Offline headless, 9 original suites, added regressions, six sizes, both ultrawide samples | | | | |
| Attached input on all five and ui2 with cmdheight=0 on all four 0.12/0.13 samples | | | | |
| Experimental grid, five original screens, one-cell round trip, events and cleanup | | | | |
| Local PTY, 22 original and added scenarios separately, mouse disabled, clipboard isolation | | | | |
| Real SSH, terminal settings and bytes each way | | | | |
| Standalone and both simulated host orders, unchanged level-1 client | | | | |
| Pinned azalea.nvim, independent clients with/without host, macOS calibration | | | | |

## Documentation & Compatibility

- [ ] The English and Chinese documentation are in sync where this change affects them.
- [ ] `api_level`, `has()`, `<= 20` public module budget, 21 `Devon*` highlight tokens (cap 24), `winborder`/global-UI isolation, and LuaCATS contracts have no unintended breaking changes.
