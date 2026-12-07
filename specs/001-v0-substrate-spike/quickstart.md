# Quickstart: v0.0.x Pre-Release Substrate Spike

**Feature**: `001-v0-substrate-spike` | **Branch**: `feat/v0-substrate-spike`

## 1. Local Prerequisites

- Git with repository hooks enabled:
  ```sh
  git config --local core.hooksPath .githooks
  ```
- For Lua execution and formatting (host machine or GitHub Actions CI):
  - Neovim `>= 0.11.0` (CI qualification targets: `0.11.0`, `0.12.0`, `0.12.6`)
  - StyLua `v2.1.0` (`stylua --check .`)

## 2. Spec Kit Feature Context

This feature is registered in `.specify/feature.json` (gitignored per checkout). Verify Spec Kit prerequisites at any time:

```sh
bash .specify/scripts/bash/check-prerequisites.sh --json --require-tasks --include-tasks
```

## 3. Running Offline Headless Tests (Once Lua Files Land)

```sh
# Format check & POSIX shell syntax
stylua --check .
sh -n tests/run.sh .githooks/pre-commit .githooks/commit-msg .githooks/pre-push

# Run the offline headless contract suite (add unshare -rn on Linux for network isolation)
NVIM_BIN=nvim sh tests/run.sh
```

## 4. Minimal Interactive Smoke Test (Standalone Custom `DevonWidget` Pane)

```lua
local devon = require("devon")
assert(devon.api_level >= 0)

local layout = devon.layout.new({
  mode = "float",
  client = "spike-demo",
  orientation = "auto",
  title = { { " Devon v0 Spike ", "DevonTitleActive" } },
  panes = {
    { name = "primary", size = { ratio = 0.4, min = 36 } },
    { name = "detail", size = { ratio = 0.6, min = 48 } },
  },
})

local ns = vim.api.nvim_create_namespace("devon_spike_detail")
layout:pane("detail"):mount({
  attach = function(_, ctx)
    local line = devon.text.compile({ { "Custom DevonWidget detail pane", "DevonOk" } })
    devon.render.apply(ctx.bufnr, ns, { lines = { line } })
  end,
  detach = function() end,
  destroy = function() end,
})

layout:open()
```

## 5. Verification Reporting

Record results separately in pull requests per [CONTRIBUTING.md](../../CONTRIBUTING.md#contributing-verification):
1. Offline headless (`0.11.0` / `0.12.0` / `0.12.6`)
2. Experimental grid snapshots (`devon.testing.grid()`)
3. PTY / SSH (`mouse = ""`)
4. Unpinned `azalea.nvim` host integration
