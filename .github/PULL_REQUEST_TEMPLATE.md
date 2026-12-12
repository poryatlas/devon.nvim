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
- For deliveries, link the authorized maintainer's sanitized acceptance record
  in the PR discussion after matching local and hosted checks. Retest a changed
  final revision. Keep raw logs and local paths private.

Stage A and governance keep the 0.11.0 floor and the 0.11.x / 0.12.x lines.
Test 0.11.0, 0.12.0, 0.12.6, 0.12.7 and 0.13.0. The [stage A acceptance record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)
governs public support until B's final passing record is published in its PR.

- Governance PRs must explain the constitutional version change and synchronize
  AGENTS.md, this template and all five bilingual pairs. Record approval,
  merged SHA on main, effective text, resolved conflicts and both CI events.
- Before B, verify that the amendment is effective and record the outcome of
  `git merge-base --is-ancestor "$GOVERNANCE_SHA" HEAD` on the B branch.
  B targets 0.12.x / 0.13.x from 0.12.0. Test 0.12.0, 0.12.7 and 0.13.0.
  Keep 0.12.6 in range. Retire only 0.11-specific adaptations and verify
  level-1 MRU order, independent snapshots and expiry by full key and generation.

| Verification layer | Version and revision | Command and evidence | Result | Notes or reason |
| --- | --- | --- | --- | --- |
| Offline headless, 9 original suites, added regressions, six layout bands (seven sizes including both ultrawide samples) | | | | |
| Attached input on every sample and ui2 with cmdheight=0 on each 0.12/0.13 sample | | | | |
| Experimental grid, five original screens, one-cell round trip, events and cleanup | | | | |
| Local PTY, 22 original and five added scenarios separately, mouse disabled, clipboard isolation | | | | |
| Real SSH, terminal settings and bytes each way | | | | |
| Standalone and both simulated host orders, unchanged level-1 client | | | | |
| Pinned azalea.nvim, independent clients with/without host, macOS calibration | | | | |

## Documentation & Compatibility

- [ ] The English and Chinese documentation are in sync where this change affects them.
- [ ] `api_level`, `has()`, `<= 20` public module budget, 21 `Devon*` highlight tokens (cap 24), `winborder`/global-UI isolation, and LuaCATS contracts have no unintended breaking changes.
