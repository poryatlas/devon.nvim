-- S5 attached UI compatibility suite: plain attached UI and vim._core.ui2 + cmdheight=0.
-- Test-only script: zero third-party dependencies, reuses attached_ui.lua and compat_probe.lua.

local script_path = vim.fn.fnamemodify(arg[0], ":p")
local script_dir = vim.fs.dirname(script_path)
local attached = dofile(script_dir .. "/helpers/attached_ui.lua")
local compat = dofile(script_dir .. "/helpers/compat_probe.lua")

local function non_empty_env(name)
  local val = vim.env[name]
  if type(val) == "string" and val ~= "" then
    return val
  end
  return nil
end

local mode = non_empty_env("DEVON_COMPAT_MODE") or "strict"
assert(
  mode == "strict" or mode == "nightly",
  "DEVON_COMPAT_MODE must be 'strict' or 'nightly', got " .. tostring(mode)
)

local profile_name = non_empty_env("DEVON_PROFILE") or "ci"
assert(
  profile_name == "ci" or profile_name == "stress",
  "DEVON_PROFILE must be 'ci' or 'stress', got " .. tostring(profile_name)
)

local scope = non_empty_env("DEVON_SCOPE")
  or (
    mode == "nightly" and "ci_nightly"
    or (vim.env.GITHUB_ACTIONS == "true" and "ci_pr" or "local_trial")
  )

local json_path = non_empty_env("DEVON_REPORT_JSON")
local md_path = non_empty_env("DEVON_REPORT_MD")
local summary_path = non_empty_env("DEVON_STEP_SUMMARY")

local command_text = string.format(
  "DEVON_COMPAT_MODE=%s DEVON_PROFILE=%s %s --headless -u NONE -i NONE --noplugin -n --cmd 'set rtp^=.' -l tests/test_compat_ui2.lua",
  mode,
  profile_name,
  vim.env.NVIM_BIN or vim.v.progpath
)

local function clean_rpc_string(value)
  if value == nil or value == vim.NIL then
    return nil
  end
  return tostring(value)
end

local function normalize_findings(raw_findings, fallback_version)
  local out = {}
  if type(raw_findings) ~= "table" then
    return out
  end
  for _, item in ipairs(raw_findings) do
    local fields = {
      severity = item.severity,
      source = item.source,
      nvim_version = clean_rpc_string(item.nvim_version) or fallback_version,
      disposition = item.disposition,
    }
    if item.in_support_range ~= nil and item.in_support_range ~= vim.NIL then
      fields.in_support_range = item.in_support_range
    end
    local msg = clean_rpc_string(item.message)
    if msg then
      fields.message = msg
    end
    local repro = clean_rpc_string(item.repro_command)
    if repro then
      fields.repro_command = repro
    end
    if item.is_devon ~= nil and item.is_devon ~= vim.NIL then
      fields.is_devon = item.is_devon
    end
    out[#out + 1] = compat.compat_finding(fields)
  end
  return out
end

-- Shared child-side bootstrap installed before requiring Devon (or enabling ui2).
local CHILD_BOOTSTRAP = [[
  local api = vim.api
  local enable_ui2 = ...
  local compat = dofile("tests/helpers/compat_probe.lua")
  local probe = compat.install_deprecate_probe()

  if enable_ui2 then
    vim.o.laststatus = 0
    vim.o.showtabline = 0
    require("vim._core.ui2").enable({})
    vim.o.cmdheight = 0
  end

  vim.o.winborder = "rounded"
  vim.o.mouse = ""
  vim.o.clipboard = ""

  local host_win = api.nvim_get_current_win()
  local state = {
    enable_ui2 = enable_ui2 == true,
    probe = probe,
    compat = compat,
    host_win = host_win,
    rounded = { "╭", "─", "╮", "│", "╯", "─", "╰", "│" },
    passed = 0,
    total = 0,
    failures = {},
  }
  DevonCompatUI = state

  function state.check(label, fn)
    state.total = state.total + 1
    local ok, err = pcall(fn)
    if ok then
      state.passed = state.passed + 1
    else
      state.failures[#state.failures + 1] = label .. ": " .. tostring(err)
      error(label .. ": " .. tostring(err), 0)
    end
  end

  function state.is_rounded(border)
    return border == "rounded" or vim.deep_equal(border, state.rounded)
  end

  function state.assert_float_cfg(win, label, min_z)
    local cfg = api.nvim_win_get_config(win)
    assert(cfg.relative ~= "", label .. " must be a floating window")
    assert(
      cfg.zindex and cfg.zindex > (min_z or 0) and cfg.zindex < 100,
      label .. " invalid zindex: " .. vim.inspect(cfg)
    )
    assert(
      state.is_rounded(cfg.border),
      label .. " expected rounded border from read-only vim.o.winborder, got " .. vim.inspect(cfg.border)
    )
    return cfg
  end

  function state.assert_globals_isolated(label)
    assert(vim.o.winborder == "rounded", label .. " mutated vim.o.winborder")
    assert(vim.o.mouse == "", label .. " mutated vim.o.mouse")
    assert(vim.o.clipboard == "", label .. " mutated vim.o.clipboard")
    if state.enable_ui2 then
      assert(vim.o.cmdheight == 0, label .. " mutated vim.o.cmdheight")
    end
  end

  function state.floating_win_details()
    local ui2_set = {}
    local ui2 = package.loaded["vim._core.ui2"]
    if type(ui2) == "table" and type(ui2.wins) == "table" then
      for _, win in pairs(ui2.wins) do
        if type(win) == "number" then
          ui2_set[win] = true
        end
      end
    end
    local details = {}
    for _, win in ipairs(api.nvim_list_wins()) do
      local cfg = api.nvim_win_get_config(win)
      if not ui2_set[win] and cfg.relative ~= "" then
        local buf = api.nvim_win_get_buf(win)
        details[#details + 1] = string.format(
          "win=%d rel=%s ft=%s z=%s",
          win,
          tostring(cfg.relative),
          tostring(vim.bo[buf].filetype),
          tostring(cfg.zindex)
        )
      end
    end
    return details
  end

  function state.review_spec(version)
    local lines = {}
    for i = 1, 24 do
      lines[i] = string.format("%s preview line %02d", version, i)
    end
    return {
      review = { id = "route-a", name = "Route A", version = version },
      lines = lines,
    }
  end

  function state.check_health()
    state.check("checkhealth devon", function()
      local prev_win = api.nvim_get_current_win()
      local prev_wins = {}
      for _, win in ipairs(api.nvim_list_wins()) do
        prev_wins[win] = true
      end
      vim.cmd("checkhealth devon")
      local hwin = api.nvim_get_current_win()
      local hbuf = api.nvim_win_get_buf(hwin)
      local lines = api.nvim_buf_get_lines(hbuf, 0, -1, false)
      local errors = {}
      for _, line in ipairs(lines) do
        if line:find("ERROR", 1, true) then
          errors[#errors + 1] = line
        end
      end
      if not prev_wins[hwin] and api.nvim_win_is_valid(hwin) then
        api.nvim_win_close(hwin, true)
      end
      if api.nvim_buf_is_valid(hbuf) and vim.bo[hbuf].filetype == "checkhealth" then
        api.nvim_buf_delete(hbuf, { force = true })
      end
      if api.nvim_win_is_valid(prev_win) then
        api.nvim_set_current_win(prev_win)
      end
      assert(#lines > 0, "checkhealth devon produced no lines")
      assert(#errors == 0, "checkhealth devon reported errors:\n" .. table.concat(errors, "\n"))
    end)
  end

  function state.finalize()
    local env = state.compat.collect_environment({ network_isolated = true })
    local findings = state.probe.findings(env.nvim_version)
    local devon_count = state.probe.devon_count()
    local all_count = state.probe.all_count()
    state.probe.uninstall()
    return {
      nvim_version = env.nvim_version,
      runtime = env.runtime,
      passed = state.passed,
      total = state.total,
      failures = state.failures,
      findings = findings,
      devon_deprecations = devon_count,
      all_deprecations = all_count,
    }
  end
]]

local function verify_confirm_preview(ui, label_prefix)
  -- 1. Default Cancel via <CR>
  ui.exec(
    [[
    local label = ...
    local s = DevonCompatUI
    s.confirm_state = { events = {}, owner = vim.api.nvim_get_current_win() }
    local cs = s.confirm_state
    cs.h = s.devon.confirm.open({
      title = "Confirm Cancel",
      message = "Verify default Cancel selection",
      preview = s.review_spec("cancel-v1"),
    }, function(ok)
      cs.done = ok
      cs.approved = cs.h and cs.h:approved()
      cs.events[#cs.events + 1] = "done:" .. tostring(ok)
    end)
    cs.h:on("confirm", function()
      cs.events[#cs.events + 1] = "confirm"
    end)
    cs.h:on("cancel", function()
      cs.events[#cs.events + 1] = "cancel"
    end)
    cs.h:on("close", function(ok)
      cs.events[#cs.events + 1] = "close:" .. tostring(ok)
    end)
    s.check(label .. " cancel float cfg", function()
      s.assert_float_cfg(cs.h.winid, label .. " confirm cancel")
      assert(cs.h.choice == "cancel", "confirm must preselect Cancel")
      s.assert_globals_isolated(label .. " confirm cancel")
    end)
  ]],
    label_prefix
  )
  ui.input("<CR>")
  ui.eventually(
    label_prefix .. " confirm cancel completion",
    [[return { DevonCompatUI.confirm_state.done ~= nil, DevonCompatUI.confirm_state.events }]]
  )
  ui.exec(
    [[
    local label = ...
    local s = DevonCompatUI
    local cs = s.confirm_state
    s.check(label .. " cancel result", function()
      assert(cs.done == false, "expected Cancel result false, got " .. tostring(cs.done))
      assert(cs.approved == nil, "cancelled confirm must not have approved payload")
      assert(vim.deep_equal(cs.events, { "cancel", "close:false", "done:false" }), vim.inspect(cs.events))
      assert(vim.api.nvim_get_current_win() == cs.owner, "confirm cancel must restore focus")
      s.assert_globals_isolated(label .. " after cancel")
    end)
  ]],
    label_prefix
  )

  -- 2. Approve via l + <CR> once armed
  ui.exec(
    [[
    local label = ...
    local s = DevonCompatUI
    s.confirm_state = { events = {}, owner = vim.api.nvim_get_current_win() }
    local cs = s.confirm_state
    cs.h = s.devon.confirm.open({
      title = "Confirm Approve",
      message = "Verify explicit approval",
      preview = s.review_spec("approve-v1"),
    }, function(ok)
      cs.done = ok
      cs.approved = cs.h and cs.h:approved()
      cs.events[#cs.events + 1] = "done:" .. tostring(ok)
    end)
    cs.h:on("confirm", function()
      cs.first = cs.h:approved()
      cs.events[#cs.events + 1] = "confirm"
    end)
    cs.h:on("cancel", function()
      cs.events[#cs.events + 1] = "cancel"
    end)
    cs.h:on("close", function(ok)
      cs.events[#cs.events + 1] = "close:" .. tostring(ok)
    end)
  ]],
    label_prefix
  )
  ui.eventually(
    label_prefix .. " confirm preview armed",
    [[return { DevonCompatUI.confirm_state.h.armed == true }]]
  )
  ui.input("l")
  ui.eventually(
    label_prefix .. " confirm choice selected",
    [[return { DevonCompatUI.confirm_state.h.choice == "confirm" }]]
  )
  ui.input("<CR>")
  ui.eventually(
    label_prefix .. " confirm approve completion",
    [[return { DevonCompatUI.confirm_state.done ~= nil, DevonCompatUI.confirm_state.events }]]
  )
  ui.exec(
    [[
    local label = ...
    local s = DevonCompatUI
    local cs = s.confirm_state
    s.check(label .. " approve result", function()
      local expected = s.review_spec("approve-v1").review
      assert(cs.done == true, "expected Approve result true, got " .. tostring(cs.done))
      assert(vim.deep_equal(cs.first, expected), vim.inspect(cs.first))
      assert(vim.deep_equal(cs.approved, expected), vim.inspect(cs.approved))
      cs.first.id = "mutated"
      assert(vim.deep_equal(cs.approved, expected), "approved payload must be cloned")
      assert(vim.deep_equal(cs.events, { "confirm", "close:true", "done:true" }), vim.inspect(cs.events))
      assert(vim.api.nvim_get_current_win() == cs.owner, "confirm approve must restore focus")
      s.assert_globals_isolated(label .. " after approve")
    end)
  ]],
    label_prefix
  )
end

local function run_plain_session()
  local result
  local ok, err = pcall(attached.run, function(ui)
    ui.exec(CHILD_BOOTSTRAP, false)

    ui.exec([[
      local s = DevonCompatUI
      s.check("ui2 disabled", function()
        assert(package.loaded["vim._core.ui2"] == nil, "vim._core.ui2 must not be loaded in plain session")
      end)

      s.devon = require("devon")
      s.table = s.devon.table.new({
        show_header = false,
        columns = { { id = "name", title = "Name" } },
      })
      s.table:render({
        { id = "r1", cells = { name = "First item" } },
        { id = "r2", cells = { name = "Second item" } },
      })
      s.layout = s.devon.layout.new({
        mode = "float",
        height = 100,
        panes = {
          { name = "primary", title = "Primary", widget = s.table },
          { name = "detail", title = "Detail" },
        },
      })
      s.check("plain layout open and winborder fallback", function()
        assert(s.layout:open() and s.layout:focus("primary"), "failed to open 2-pane float layout")
        s.primary = assert(s.layout:winid("primary"))
        s.detail = assert(s.layout:winid("detail"))
        s.assert_float_cfg(s.primary, "plain primary")
        s.assert_float_cfg(s.detail, "plain detail")
        s.assert_globals_isolated("plain layout open")
      end)

      s.follow = s.devon.preview.follow(s.table:selection_source(), s.layout:pane("detail"), function(id, ctx)
        return { lines = { "preview:" .. tostring(id), "token:" .. tostring(ctx.token) } }
      end)
    ]])

    ui.eventually(
      "plain preview.follow initial render",
      [[
      local buf = DevonCompatUI.layout:pane("detail"):bufnr()
      local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
      return { line == "preview:r1", line }
    ]]
    )

    ui.exec([[
      local s = DevonCompatUI
      assert(s.table:select_by_id("r2", s.layout:winid("primary")))
    ]])
    ui.eventually(
      "plain preview.follow updated render",
      [[
      local buf = DevonCompatUI.layout:pane("detail"):bufnr()
      local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
      return { line == "preview:r2", line }
    ]]
    )

    ui.exec([[
      local s = DevonCompatUI
      s.check("plain toggle_zoom", function()
        assert(s.layout:toggle_zoom("primary"), "toggle_zoom in failed")
        assert(s.layout:winid("primary") ~= nil and s.layout:winid("detail") == nil)
        assert(s.layout:toggle_zoom(), "toggle_zoom out failed")
        assert(s.layout:winid("primary") ~= nil and s.layout:winid("detail") ~= nil)
      end)
      s.primary = assert(s.layout:winid("primary"))
      s.prompt_events = {}
      s.prompt = s.devon.prompt({ owner_win = s.primary, default = "plain " }, function(value)
        s.prompt_events[#s.prompt_events + 1] = { "done", value, vim.api.nvim_get_current_win() }
      end)
      s.prompt:on("submit", function(value)
        s.prompt_events[#s.prompt_events + 1] = { "submit", value, vim.api.nvim_get_current_win() }
      end)
      s.prompt:on("close", function(value)
        s.prompt_events[#s.prompt_events + 1] = { "close", value, vim.api.nvim_get_current_win() }
      end)
      s.check("plain prompt float cfg", function()
        local pwin = assert(s.prompt.winid)
        s.assert_float_cfg(pwin, "plain prompt", vim.api.nvim_win_get_config(s.primary).zindex)
      end)
    ]])
    ui.eventually(
      "plain prompt Insert mode",
      [[return { vim.api.nvim_get_mode().mode == "i" and vim.bo.filetype == "devon_prompt" }]]
    )
    ui.input("词<CR>")
    ui.eventually(
      "plain prompt commit",
      [[
      local s = DevonCompatUI
      return { not s.prompt:is_open() and vim.api.nvim_get_current_win() == s.primary, s.prompt_events }
    ]]
    )
    ui.exec([[
      local s = DevonCompatUI
      s.check("plain prompt result", function()
        local expected = {
          { "submit", "plain 词", s.primary },
          { "close", "plain 词", s.primary },
          { "done", "plain 词", s.primary },
        }
        assert(vim.deep_equal(s.prompt_events, expected), vim.inspect(s.prompt_events))
        s.assert_globals_isolated("plain after prompt")
      end)
    ]])

    verify_confirm_preview(ui, "plain")

    ui.resize(80, 24)
    ui.eventually(
      "plain resize 80x24",
      [[
      local s = DevonCompatUI
      local state = { vim.o.columns, vim.o.lines, s.layout:orientation() }
      return { state[1] == 80 and state[2] == 24 and s.layout:winid("primary") ~= nil, state }
    ]]
    )
    ui.resize(120, 40)
    ui.eventually(
      "plain resize 120x40",
      [[
      local s = DevonCompatUI
      local state = { vim.o.columns, vim.o.lines, s.layout:orientation() }
      return { state[1] == 120 and state[2] == 40 and state[3] == "horizontal", state }
    ]]
    )
    ui.exec([[
      local s = DevonCompatUI
      s.check("plain resize intact", function()
        s.assert_float_cfg(assert(s.layout:winid("primary")), "plain resized primary")
        s.assert_float_cfg(assert(s.layout:winid("detail")), "plain resized detail")
        s.assert_globals_isolated("plain after resize")
      end)
    ]])

    ui.exec([[DevonCompatUI.check_health()]])

    ui.exec([[
      local s = DevonCompatUI
      s.check("plain close_all cleanup", function()
        s.follow:destroy()
        s.devon.close_all()
        s.layout:destroy()
        local lingering = s.floating_win_details()
        assert(#lingering == 0, "lingering floating windows after close_all: " .. table.concat(lingering, ", "))
        assert(vim.api.nvim_get_current_win() == s.host_win, "focus not restored to host window")
        assert(vim.v.errmsg == "", "unexpected vim.v.errmsg: " .. vim.v.errmsg)
        assert(package.loaded["vim._core.ui2"] == nil, "vim._core.ui2 unexpectedly loaded")
        s.assert_globals_isolated("plain final")
      end)
    ]])

    result = ui.exec([[return DevonCompatUI.finalize()]])
  end)

  if not ok then
    return nil, tostring(err)
  end
  return result, nil
end

local function run_ui2_session()
  local result
  local ok, err = pcall(attached.run, function(ui)
    ui.exec(CHILD_BOOTSTRAP, true)

    ui.exec([[
      local s = DevonCompatUI
      s.check("ui2 enabled and cmdheight=0", function()
        assert(package.loaded["vim._core.ui2"] ~= nil, "vim._core.ui2 must be loaded")
        assert(vim.o.cmdheight == 0, "expected cmdheight == 0")
      end)

      s.devon = require("devon")
      s.layout = s.devon.layout.new({
        mode = "float",
        height = 100,
        panes = {
          { name = "primary", title = "Primary" },
          { name = "detail", title = "Detail" },
        },
      })
      s.check("ui2 layout open and cmdheight=0 row reclamation", function()
        assert(s.layout:open() and s.layout:focus("primary"), "failed to open 2-pane float layout")
        s.primary = assert(s.layout:winid("primary"))
        s.detail = assert(s.layout:winid("detail"))
        local pcfg = s.assert_float_cfg(s.primary, "ui2 primary")
        local dcfg = s.assert_float_cfg(s.detail, "ui2 detail")
        assert(pcfg.height == vim.o.lines - 2, "primary height mismatch: " .. vim.inspect(pcfg))
        assert(dcfg.height == vim.o.lines - 2, "detail height mismatch: " .. vim.inspect(dcfg))
        s.assert_globals_isolated("ui2 layout open")
      end)

      s.prompt_events = {}
      s.prompt = s.devon.prompt({ owner_win = s.primary, default = "ui2 " }, function(value)
        s.prompt_events[#s.prompt_events + 1] = { "done", value, vim.api.nvim_get_current_win() }
      end)
      s.prompt:on("submit", function(value)
        s.prompt_events[#s.prompt_events + 1] = { "submit", value, vim.api.nvim_get_current_win() }
      end)
      s.prompt:on("close", function(value)
        s.prompt_events[#s.prompt_events + 1] = { "close", value, vim.api.nvim_get_current_win() }
      end)
      s.check("ui2 prompt float cfg", function()
        local pwin = assert(s.prompt.winid)
        s.assert_float_cfg(pwin, "ui2 prompt", vim.api.nvim_win_get_config(s.primary).zindex)
      end)
    ]])
    ui.eventually(
      "ui2 prompt Insert mode",
      [[return { vim.api.nvim_get_mode().mode == "i" and vim.bo.filetype == "devon_prompt" }]]
    )
    assert(ui.rpc("nvim_paste", "pasted 词", false, -1), "nvim_paste failed in ui2 prompt")
    ui.eventually(
      "ui2 prompt received paste",
      [[return { vim.api.nvim_get_current_line() == "ui2 pasted 词", vim.api.nvim_get_current_line() }]]
    )
    ui.input("<CR>")
    ui.eventually(
      "ui2 prompt commit",
      [[
      local s = DevonCompatUI
      return { not s.prompt:is_open() and vim.api.nvim_get_current_win() == s.primary, s.prompt_events }
    ]]
    )
    ui.exec([[
      local s = DevonCompatUI
      s.check("ui2 prompt paste result", function()
        local expected = {
          { "submit", "ui2 pasted 词", s.primary },
          { "close", "ui2 pasted 词", s.primary },
          { "done", "ui2 pasted 词", s.primary },
        }
        assert(vim.deep_equal(s.prompt_events, expected), vim.inspect(s.prompt_events))
        assert(vim.v.errmsg == "", "unexpected vim.v.errmsg after paste prompt: " .. vim.v.errmsg)
        s.assert_globals_isolated("ui2 after prompt")
      end)
    ]])

    verify_confirm_preview(ui, "ui2")

    ui.exec([[
      local s = DevonCompatUI
      s.check("ui2 toggle_zoom", function()
        assert(s.layout:toggle_zoom("primary"), "ui2 toggle_zoom in failed")
        assert(s.layout:winid("primary") ~= nil and s.layout:winid("detail") == nil)
        s.assert_float_cfg(assert(s.layout:winid("primary")), "ui2 zoomed primary")
        assert(s.layout:toggle_zoom(), "ui2 toggle_zoom out failed")
        assert(s.layout:winid("primary") ~= nil and s.layout:winid("detail") ~= nil)
        s.assert_globals_isolated("ui2 after toggle_zoom")
      end)
    ]])

    -- Resize cycle: 120x40 -> 60x20 -> 120x40 verifying cmdheight == 0, zindex/border intact
    local resize_steps = {
      { cols = 60, rows = 20 },
      { cols = 120, rows = 40 },
    }
    for _, step in ipairs(resize_steps) do
      ui.resize(step.cols, step.rows)
      ui.eventually(
        string.format("ui2 resize %dx%d", step.cols, step.rows),
        [[
        local cols, rows = ...
        local s = DevonCompatUI
        local state = { vim.o.columns, vim.o.lines, vim.o.cmdheight, s.layout:orientation() }
        return { state[1] == cols and state[2] == rows and s.layout:winid("primary") ~= nil, state }
      ]],
        step.cols,
        step.rows
      )
      ui.exec(
        [[
        local cols, rows = ...
        local s = DevonCompatUI
        s.check(string.format("ui2 resize %dx%d invariants", cols, rows), function()
          assert(vim.o.cmdheight == 0, "cmdheight changed during resize")
          local orient = s.layout:orientation()
          local primary = assert(s.layout:winid("primary"))
          local pcfg = s.assert_float_cfg(primary, string.format("ui2 %dx%d primary", cols, rows))
          assert(pcfg.row >= 0 and pcfg.col >= 0, "primary origin out of bounds")
          assert(pcfg.row + pcfg.height + 2 <= rows, "primary height out of bounds: " .. vim.inspect(pcfg))
          assert(pcfg.col + pcfg.width + 2 <= cols, "primary width out of bounds: " .. vim.inspect(pcfg))
          if orient == "horizontal" or orient == "single" then
            assert(pcfg.height == rows - 2, "primary height mismatch after resize: " .. vim.inspect(pcfg))
          end
          local detail = s.layout:winid("detail")
          if detail then
            local dcfg = s.assert_float_cfg(detail, string.format("ui2 %dx%d detail", cols, rows))
            assert(dcfg.row >= 0 and dcfg.col >= 0, "detail origin out of bounds")
            assert(dcfg.row + dcfg.height + 2 <= rows, "detail height out of bounds: " .. vim.inspect(dcfg))
            assert(dcfg.col + dcfg.width + 2 <= cols, "detail width out of bounds: " .. vim.inspect(dcfg))
            if orient == "horizontal" then
              assert(dcfg.height == rows - 2, "detail height mismatch after resize: " .. vim.inspect(dcfg))
            end
          end
          assert(vim.v.errmsg == "", "unexpected vim.v.errmsg after resize: " .. vim.v.errmsg)
          s.assert_globals_isolated(string.format("ui2 resize %dx%d", cols, rows))
        end)
      ]],
        step.cols,
        step.rows
      )
    end

    ui.exec([[DevonCompatUI.check_health()]])

    ui.exec([[
      local s = DevonCompatUI
      s.check("ui2 close_all cleanup", function()
        s.devon.close_all()
        s.layout:destroy()
        local lingering = s.floating_win_details()
        assert(#lingering == 0, "lingering Devon floating windows after close_all: " .. table.concat(lingering, ", "))
        assert(s.layout:winid("primary") == nil and s.layout:winid("detail") == nil, "layout panes lingered")
        assert(vim.api.nvim_get_current_win() == s.host_win, "focus not restored to host window")
        assert(vim.o.cmdheight == 0, "cmdheight mutated on close_all")
        assert(vim.v.errmsg == "", "unexpected vim.v.errmsg: " .. vim.v.errmsg)
        s.assert_globals_isolated("ui2 final")
      end)
    ]])

    result = ui.exec([[return DevonCompatUI.finalize()]])
  end)

  if not ok then
    return nil, tostring(err)
  end
  return result, nil
end

local sessions = {
  { id = "S5_attached_plain", layer = "attached_plain", runner = run_plain_session },
  { id = "S5_attached_ui2", layer = "attached_ui2", runner = run_ui2_session },
}

local runs = {}
local all_findings = {}
local host_env = compat.collect_environment({ network_isolated = true })

for _, session in ipairs(sessions) do
  local res, err = session.runner()
  if res then
    local env = compat.collect_environment({
      nvim_version = clean_rpc_string(res.nvim_version) or host_env.nvim_version,
      runtime = clean_rpc_string(res.runtime) or host_env.runtime,
      network_isolated = true,
    })
    host_env = env
    local session_findings = normalize_findings(res.findings, env.nvim_version)
    for _, finding in ipairs(session_findings) do
      all_findings[#all_findings + 1] = finding
    end
    local session_eval = compat.evaluate_mode(mode, {}, session_findings)
    local run_status = session_eval.status
    local run_exit = session_eval.exit_code
    local failure_summary = vim.NIL
    if res.passed < res.total or run_status == "fail" then
      run_status = "fail"
      run_exit = 1
      local parts = {}
      if type(res.failures) == "table" and #res.failures > 0 then
        parts[#parts + 1] = table.concat(res.failures, "; ")
      end
      if (res.devon_deprecations or 0) > 0 then
        parts[#parts + 1] = string.format("%d Devon deprecation(s)", res.devon_deprecations)
      end
      failure_summary = #parts > 0 and table.concat(parts, "; ") or "session failed"
    end
    runs[#runs + 1] = compat.scenario_run({
      scenario = session.id,
      layer = session.layer,
      profile = { tier = profile_name, scope = scope },
      environment = env,
      status = run_status,
      assertions = {
        passed = res.passed,
        total = res.total,
        command = command_text,
        exit_code = run_exit,
        failure_summary = failure_summary,
      },
    })
  else
    all_findings[#all_findings + 1] = compat.compat_finding({
      severity = "hard_failure",
      source = session.id,
      nvim_version = host_env.nvim_version,
      disposition = "fix_required",
      message = err,
      repro_command = command_text,
    })
    runs[#runs + 1] = compat.scenario_run({
      scenario = session.id,
      layer = session.layer,
      profile = { tier = profile_name, scope = scope },
      environment = host_env,
      status = "fail",
      assertions = {
        passed = 0,
        total = 1,
        command = command_text,
        exit_code = 1,
        failure_summary = err,
      },
    })
  end
end

local evaluation = compat.evaluate_mode(mode, runs, all_findings)
if #evaluation.warnings > 0 then
  compat.emit_gha_warnings(evaluation.warnings)
end

local report = {
  title = "Devon S5 Attached UI Compatibility Report",
  mode = mode,
  status = evaluation.status,
  exit_code = evaluation.exit_code,
  environment = host_env,
  evaluation = evaluation,
  runs = runs,
  findings = all_findings,
  warnings = evaluation.warnings,
}

if json_path or md_path or summary_path then
  compat.write_report(report, {
    json_path = json_path,
    md_path = md_path,
    summary_path = summary_path,
  })
end

for _, run in ipairs(runs) do
  local a = run.assertions
  io.stdout:write(
    string.format(
      "%s %s (%s): %d/%d assertions, exit=%d%s\n",
      run.status == "fail" and "FAIL" or string.upper(run.status),
      run.scenario,
      run.environment.nvim_version,
      a.passed,
      a.total,
      a.exit_code,
      a.failure_summary ~= vim.NIL and (" | " .. tostring(a.failure_summary)) or ""
    )
  )
end
io.stdout:write(
  string.format(
    "SUMMARY test_compat_ui2 mode=%s profile=%s status=%s findings=%d exit=%d\n",
    mode,
    profile_name,
    evaluation.status,
    #all_findings,
    evaluation.exit_code
  )
)
io.stdout:flush()

if evaluation.exit_code ~= 0 then
  os.exit(evaluation.exit_code)
end
