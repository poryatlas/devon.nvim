## Summary

<!-- Describe the change and the problem it addresses. -->

## Related Scope

- Relevant `docs/PRD.md`, `docs/DESIGN.md`, or `docs/ROADMAP.md` section
- Milestone or issue

## Verification

- [ ] Applicable automated checks passed (`sh -n`, link/anchor checks, secret scan, StyLua, or offline headless tests).
- [ ] `git diff --check` passed and the diff contains only intended changes.

| Verification tier | Neovim / tool versions | Command(s) | Result (`pass` / `fail` / `unavailable`) | Notes or unavailable reason |
| --- | --- | --- | --- | --- |
| Offline headless (`0.11` / `0.12`, 6-point matrix & `0.12` `ui2`) | | | | |
| Grid snapshots (`experimental`) | | | | |
| PTY / SSH (`mouse = ""` & redraw) | | | | |
| Host / standalone client integration | | | | |

## Documentation & Compatibility

- [ ] The English and Chinese documentation are in sync where this change affects them.
- [ ] `api_level`, `has()`, `<= 20` public module budget, 21 `Devon*` highlight tokens (cap 24), `winborder`/global-UI isolation, and LuaCATS contracts have no unintended breaking changes.
