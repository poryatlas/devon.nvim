local api, fn = vim.api, vim.fn
local devon
local cases = {}
local modes = { "float", "split" }

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function contains(value, substring, label)
  assert(value:find(substring, 1, true), label .. " in " .. vim.inspect(value))
end

local function expect_error(label, work, reason)
  local ok, err = pcall(work)
  assert(not ok, label .. " must fail")
  local diagnostic = tostring(err):lower()
  contains(diagnostic, reason:lower(), label)
  return diagnostic
end

local function with_replacement(target, key, wrap, work)
  local original = target[key]
  target[key] = wrap(original)
  local ok, result = xpcall(work, debug.traceback)
  target[key] = original
  if not ok then
    error(result, 0)
  end
  return result
end

local function scheduled_checkpoint()
  local reached = false
  -- A check handle lets coalescers waiting on the next idle phase enqueue their work first.
  local check = assert(vim.uv.new_check())
  assert(check:start(function()
    check:stop()
    check:close()
    vim.schedule(function()
      reached = true
    end)
  end))
  assert(
    vim.wait(2000, function()
      return reached
    end, 1),
    "scheduled checkpoint did not run"
  )
  expect("", vim.v.errmsg, "scheduled work has no editor errors")
end

local function keys(sequence)
  api.nvim_feedkeys(api.nvim_replace_termcodes(sequence, true, false, true), "mx", false)
end

local function mapping(bufnr, key, mode)
  return api.nvim_buf_call(bufnr, function()
    return fn.maparg(key, mode or "n", false, true)
  end)
end

local function lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function row_text(count)
  local contents = {}
  for row = 1, count do
    contents[row] = ("row %02d content"):format(row)
  end
  return contents
end

local function code_buffer(contents)
  local bufnr = api.nvim_create_buf(false, false)
  api.nvim_buf_set_lines(bufnr, 0, -1, true, contents or { "caller code" })
  vim.bo[bufnr].filetype = "lua"
  vim.bo[bufnr].modified = false
  return bufnr
end

local function expect_render_denied(bufnr, reason)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local ns = api.nvim_create_namespace("")
  expect_error("rendering into the native buffer target", function()
    devon.render.apply(bufnr, ns, {
      lines = { { text = "replacement", spans = { { 0, 1, hl = "DevonWarn" } } } },
    })
  end, reason)
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "refused render makes no buffer writes")
  expect({}, api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, {}), "refused render adds no extmarks")
end

local function expect_readonly_borrow(bufnr)
  expect("borrowed_readonly", assert(devon.buf.record(bufnr)).mode, "caller buffer has a borrow")
  expect_render_denied(bufnr, "does not allow render text writes")
end

local function editor_state()
  return {
    windows = api.nvim_list_wins(),
    autocmds = api.nvim_get_autocmds({}),
    highlights = api.nvim_get_hl(0, { link = true }),
    winborder = vim.o.winborder,
    mouse = vim.o.mouse,
    clipboard = vim.o.clipboard,
    notify = vim.notify,
  }
end

local function expect_silent_refusal(work)
  expect({}, fn.getcompletion("Devon", "highlight"), "refusal starts with an uninitialized theme")
  local before = editor_state()
  local notifications = {}
  with_replacement(vim, "notify", function()
    return function(message)
      notifications[#notifications + 1] = message
    end
  end, function()
    work()
    scheduled_checkpoint()
    expect({}, notifications, "fit refusal emits zero notifications")
  end)
  expect(before, editor_state(), "fit refusal changes zero windows, autocmds, or highlights")
end

local function with_available_area(mode, area_for, work)
  local key = mode == "float" and "popup_opts" or "split_opts"
  return with_replacement(devon.style, key, function(resolve)
    return function(opts, ...)
      local area = area_for(opts)
      return resolve(area and vim.tbl_extend("force", opts or {}, area) or opts, ...)
    end
  end, work)
end

local function fragments_text(fragments)
  local parts = {}
  for i, fragment in ipairs(fragments or {}) do
    parts[i] = type(fragment) == "table" and fragment[1] or fragment
  end
  return table.concat(parts)
end

local function ordinary_windows(tab)
  return vim.tbl_filter(function(winid)
    return api.nvim_win_get_config(winid).relative == ""
  end, api.nvim_tabpage_list_wins(tab))
end

local function new_grid(cols, rows)
  -- With no attached UI, a new tab allocates its ordinary window at the requested size.
  local old = api.nvim_get_current_tabpage()
  vim.o.columns, vim.o.lines = cols, rows
  vim.cmd.tabnew()
  vim.cmd("tabclose " .. api.nvim_tabpage_get_number(old))
  return api.nvim_get_current_win()
end

-- T018: window lifetime, geometry and chrome.

function cases.window_lifecycle()
  local registry_calls = {}
  with_replacement(devon.guard, "register_instance", function(register)
    return function(entry)
      local destroy = entry.destroy
      entry.destroy = function()
        registry_calls[#registry_calls + 1] = entry.client
        destroy()
      end
      return register(entry)
    end
  end, function()
    for _, mode in ipairs(modes) do
      local opts = { client = mode, attachment = "owned_editable", position = "right", width = 24 }
      local win = devon.win.new(mode, opts)
      expect(false, win:is_open(), mode .. " starts closed")
      expect(nil, win:winid(), mode .. " starts without a window")

      local winid = assert(win:open())
      local bufnr = win:bufnr()
      expect(winid, win:open(), mode .. " repeated open preserves the window")
      expect(true, win:is_open(), mode .. " is open")
      expect(winid, win:winid(), mode .. " returns its window ID")
      expect(bufnr, api.nvim_win_get_buf(winid), mode .. " returns its native buffer ID")
      expect(true, vim.bo[bufnr].modifiable, mode .. " unlocks its editable buffer")

      win:update({ width = 20 })
      expect(winid, win:winid(), mode .. " update preserves the window")
      expect(20, api.nvim_win_get_width(winid), mode .. " update reaches the native window")
      win:close()
      expect(false, win:is_open(), mode .. " closes logically")
      expect(nil, win:winid(), mode .. " clears its public window ID")
      expect(false, api.nvim_win_is_valid(winid), mode .. " closes physically")
      expect(true, api.nvim_buf_is_valid(bufnr), mode .. " close retains its buffer")
      expect(bufnr, win:bufnr(), mode .. " retains its buffer ID")
      expect(false, vim.bo[bufnr].modifiable, mode .. " close locks editing")

      winid = assert(win:open())
      expect(bufnr, api.nvim_win_get_buf(winid), mode .. " reopens on the same buffer")
      expect(true, vim.bo[bufnr].modifiable, mode .. " reopen unlocks editing")
      win:destroy()
      expect(false, api.nvim_win_is_valid(winid), mode .. " destroy closes the window")
      expect(false, api.nvim_buf_is_valid(bufnr), mode .. " destroy deletes its scratch buffer")
      local calls_before = #registry_calls
      devon.close_all({ client = mode })
      expect(calls_before, #registry_calls, mode .. " destroy unregisters from guard")

      local closed = devon.win.new(mode, opts)
      assert(closed:open())
      local closed_buf = closed:bufnr()
      closed:close()
      devon.close_all({ client = mode })
      expect(mode, registry_calls[calls_before + 1], mode .. " retains the closed guard entry")
      expect(calls_before + 1, #registry_calls, mode .. " guard disposes the closed instance once")
      expect(false, api.nvim_buf_is_valid(closed_buf), mode .. " guard deletes the closed buffer")
    end
  end)
end

function cases.unchanged_named_border_under_double_width()
  vim.o.ambiwidth = "double"
  local popup = devon.popup({
    icons = "unicode",
    width = 9,
    height = 3,
    enter = false,
    border = "rounded",
  })
  local id = assert(popup:open())
  popup:set_chrome("left", { "Long title on a narrow float" })
  scheduled_checkpoint()
  -- A different instance has since resolved its own icon preset.
  devon.theme.resolve_icons("nerd")
  local before, writes = devon.theme.diagnostics(), 0
  with_replacement(api, "nvim_win_set_config", function(configure)
    return function(win, config)
      if win == id then
        writes = writes + 1
      end
      return configure(win, config)
    end
  end, function()
    api.nvim_exec_autocmds("VimResized", { modeline = false })
    scheduled_checkpoint()
  end)
  expect(0, writes, "an expanded named border must not trigger a reconfiguration")
  expect(before, devon.theme.diagnostics(), "unchanged geometry must preserve icon diagnostics")
  popup:destroy()
end

function cases.window_fit_declines_silently()
  local area
  for _, mode in ipairs(modes) do
    with_available_area(mode, function()
      return area
    end, function()
      for _, size in ipairs({ { 0, 1 }, { 1, 0 } }) do
        area = { avail_width = size[1], avail_height = size[2] }
        local resolve = mode == "float" and devon.style.popup_opts or devon.style.split_opts
        expect(
          false,
          resolve({ border = "single", position = "right" }).fits,
          "zero-axis style does not fit"
        )
        local win = devon.win.new(mode, { border = "single", position = "right" })
        expect_silent_refusal(function()
          expect(nil, win:open(), mode .. " zero-axis open declines")
          expect(false, win:is_open(), mode .. " fit refusal stays closed")
          expect(nil, win:winid(), mode .. " fit refusal publishes no window ID")
        end)
        win:destroy()
      end
    end)
  end
end

function cases.window_fit_rescue_and_configured_border()
  local opts = { border = "single", title = "Tiny", padding = 0, avail_width = 1, avail_height = 1 }
  local fit = devon.style.popup_opts(opts)
  expect(true, fit.fits, "1x1 borderless fit")
  expect(true, fit.degraded_border, "1x1 degrades its configured border")
  expect("none", fit.border, "1x1 resolves to a borderless float")
  expect("none", fit.config.border, "1x1 supplies an explicit native border")
  local area = { avail_width = 1, avail_height = 1 }
  with_available_area("float", function()
    return area
  end, function()
    local tiny = devon.win.new("float", opts)
    local winid = assert(tiny:open(), "the rescued float opens")
    local config = api.nvim_win_get_config(winid)
    expect(true, tiny:is_open(), "the rescued window stays open")
    expect({ 1, 1 }, { config.width, config.height }, "the rescued float has a 1x1 interior")
    assert(config.border == "none", "the rescued native window is borderless")
    expect("", vim.wo[winid].winbar, "one-row borderless float omits its requested title")
    tiny:destroy()

    area = nil
    new_grid(40, 12)
    local border = { "+", "-", "+", "|", "+", "-", "+", "|" }
    local ordinary = devon.win.new("float", { border = border })
    config = api.nvim_win_get_config(assert(ordinary:open()))
    expect(border, config.border, "ordinary 40x12 float retains its configured border")
    assert(config.width > 0 and config.height > 0, "40x12 float has a positive interior")
    ordinary:destroy()
  end)
end

function cases.chrome_fit_ladder()
  local slots = {
    left = { { "Detail title", "DevonTitle" } },
    center = { { "center metadata", "DevonDim" } },
    right = { { "r refresh | o open | q quit", "DevonKey" } },
    counter = { { "12/80", "DevonMuted" } },
  }
  local input = vim.deepcopy(slots)
  local before = editor_state()
  local rows = {
    {
      width = 70,
      left = "Detail title",
      center = "center metadata",
      right = "r refresh | o open | q quit 12/80",
    },
    { width = 46, left = "Detail title", center = "", right = "r refresh | o open | q quit 12/80" },
    { width = 27, left = "Detail title", center = "", right = "g? help 12/80" },
    { width = 13, left = "Detail>", center = "", right = "12/80" },
    { width = 5, left = "Deta>", center = "", right = "" },
    {
      width = 70,
      left = "",
      center = "",
      right = "",
      opts = { height = 1, borderless_float = true },
    },
  }
  for index, row in ipairs(rows) do
    local level = index - 1
    local label = "chrome L" .. level
    local result = devon.chrome.fit(slots, row.width, row.opts)
    expect(level, result.level, label .. " degradation level")
    expect(row.left, fragments_text(result.left), label .. " left fragments")
    expect(row.center, fragments_text(result.center), label .. " center fragments")
    expect(row.right, fragments_text(result.right), label .. " right fragments")
    expect(level == 5, result.omit_winbar, label .. " omit_winbar")
  end
  scheduled_checkpoint()
  expect(input, slots, "chrome.fit preserves its input")
  expect(before, editor_state(), "chrome.fit creates zero windows, autocmds, or highlights")
end

function cases.chrome_bordered_float()
  local winid, footer_writes
  with_replacement(api, "nvim_win_set_config", function(set_config)
    return function(target, config)
      if target == winid and config.footer ~= nil then
        footer_writes = footer_writes + 1
      end
      return set_config(target, config)
    end
  end, function()
    local origin = api.nvim_get_current_win()
    local title = { { "Routes 50%", { "DevonTitle", "DevonAccent" } } }
    local footer = { { "q close", { "DevonFooter", "DevonKey" } } }
    local win = devon.win.new("float", {
      attachment = "owned_editable",
      border = "single",
      width = 50,
      height = 8,
      title = title,
      title_pos = "center",
    })
    winid, footer_writes = assert(win:open()), 0
    win:set_chrome("right", footer)
    local config = api.nvim_win_get_config(winid)
    expect(title, config.title, "native float title preserves the ordered highlight array")
    expect("center", config.title_pos, "native float title position")
    expect(footer, config.footer, "native float footer preserves the ordered highlight array")

    local bufnr = win:bufnr()
    expect(1, api.nvim_buf_line_count(bufnr), "initial footer fits the one-line buffer")
    api.nvim_buf_set_lines(bufnr, 0, -1, true, row_text(20))
    scheduled_checkpoint()
    local function footer_text()
      return fragments_text(api.nvim_win_get_config(winid).footer)
    end
    contains(footer_text(), "1/20", "growing the buffer adds an overflow counter")
    local watchers = api.nvim_get_autocmds({ event = "CursorMoved", buffer = bufnr })
    expect(1, #watchers, "overflow has one buffer-local CursorMoved watcher")
    assert(watchers[1].group, "overflow watcher belongs to a disposable augroup")

    api.nvim_win_set_cursor(winid, { 3, 0 })
    api.nvim_set_current_win(origin)
    api.nvim_exec_autocmds("CursorMoved", { modeline = false })
    scheduled_checkpoint()
    contains(footer_text(), "1/20", "caller CursorMoved does not update the Devon footer")

    assert(win:focus())
    local writes_before = footer_writes
    for _, row in ipairs({ 4, 8, 12 }) do
      api.nvim_win_set_cursor(winid, { row, 0 })
      api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr, modeline = false })
    end
    expect(writes_before, footer_writes, "CursorMoved updates defer")
    scheduled_checkpoint()
    expect(writes_before + 1, footer_writes, "cursor burst writes the footer once")
    contains(footer_text(), "12/20", "coalesced overflow position uses the latest cursor")

    api.nvim_buf_set_lines(bufnr, 0, -1, true, row_text(2))
    scheduled_checkpoint()
    expect(footer, api.nvim_win_get_config(winid).footer, "shrinking clears only the counter")
    expect(
      {},
      api.nvim_get_autocmds({ event = "CursorMoved", buffer = bufnr }),
      "counter watcher is released"
    )
    win:destroy()
  end)
end

function cases.literal_title_and_winbar()
  assert(vim.env.HOME and vim.env.HOME ~= "")
  local title = "~/repo $HOME 50%"
  for _, border in ipairs({ "single", "none" }) do
    for _, width in ipairs({ 36, 10 }) do
      local popup =
        devon.popup({ width = width, height = 5, title = title, border = border, enter = false })
      local id = assert(popup:open())
      local text
      if border == "single" then
        text = table.concat(vim.tbl_map(function(chunk)
          return chunk[1]
        end, api.nvim_win_get_config(id).title))
      else
        text = vim.trim(
          api.nvim_eval_statusline(
            vim.wo[id].winbar,
            { winid = id, use_winbar = true, maxwidth = width }
          ).str
        )
      end
      if width == 36 then
        expect(title, text, "literal " .. border .. " title")
      else
        assert(
          fn.strdisplaywidth(text) <= width
            and text:sub(1, 6) == "~/repo"
            and title:sub(1, #text - 1) == text:sub(1, -2),
          vim.inspect(text)
        )
      end
      popup:destroy()
    end
  end
end

function cases.width_rules_reflow_chrome()
  local title = ("·"):rep(8)
  local function open(border)
    local popup = devon.popup({
      width = 8,
      height = 5,
      title = title,
      border = border,
      icons = "ascii",
      enter = false,
      help_key = false,
    })
    return popup, assert(popup:open())
  end
  local framed, first = open("single")
  local bare, second = open("none")
  local function check(wide)
    api.nvim_exec_autocmds("SafeState", {})
    scheduled_checkpoint()
    local native = table.concat(vim.tbl_map(function(chunk)
      return chunk[1]
    end, api.nvim_win_get_config(first).title))
    -- Measure the stored bar without Neovim clipping it to the window for us.
    local bar = vim.trim(
      api.nvim_eval_statusline(
        vim.wo[second].winbar,
        { winid = second, use_winbar = true, maxwidth = 100 }
      ).str
    )
    local expected = wide and ("·"):rep(3) .. ">" or title
    expect(expected, native, "native title follows cell widths")
    expect(expected, bar, "winbar follows cell widths")
    assert(fn.strdisplaywidth(native) <= 8 and fn.strdisplaywidth(bar) <= 8)
  end
  check(false)
  vim.o.ambiwidth = "double"
  devon.theme.resolve_icons("nerd")
  local diagnostics = devon.theme.diagnostics()
  check(true)
  expect(diagnostics, devon.theme.diagnostics(), "chrome reflow preserves other icon diagnostics")
  vim.o.ambiwidth = "single"
  check(false)
  fn.setcellwidths({ { 0xb7, 0xb7, 2 } })
  check(true)
  fn.setcellwidths({})
  check(false)
  framed:destroy()
  bare:destroy()
end

function cases.width_rules_preserve_host_chrome()
  devon.setup()
  local before = api.nvim_get_autocmds({})
  local function apply(border)
    local id = api.nvim_open_win(api.nvim_create_buf(false, true), false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 8,
      height = 4,
      border = border,
    })
    local text = ("·"):rep(8)
    devon.chrome.apply({ winid = id }, { left = text, right = border == "single" and text or nil })
    return id
  end
  local first, second = apply("single"), apply("none")
  vim.o.ambiwidth = "double"
  api.nvim_exec_autocmds("SafeState", {})
  -- Host writes can arrive after invalidation but before the scheduled paint.
  api.nvim_win_set_config(first, { title = "Host" })
  vim.wo[second].winbar = "Host"
  scheduled_checkpoint()
  local cfg = api.nvim_win_get_config(first)
  expect("Host", fragments_text(cfg.title), "host owns the replacement title")
  expect("g? help", fragments_text(cfg.footer), "Devon still owns the compact footer")
  expect("Host", vim.wo[second].winbar, "host owns the replacement winbar")
  api.nvim_win_set_config(first, { footer = "New" })
  vim.o.ambiwidth = "single"
  api.nvim_exec_autocmds("SafeState", {})
  scheduled_checkpoint()
  expect(
    "New",
    fragments_text(api.nvim_win_get_config(first).footer),
    "host owns the replacement footer"
  )
  api.nvim_create_autocmd("User", {
    pattern = "CloseChrome",
    once = true,
    callback = function()
      api.nvim_win_close(first, true)
      api.nvim_win_close(second, true)
    end,
  })
  api.nvim_exec_autocmds("User", { pattern = "CloseChrome" })
  api.nvim_exec_autocmds("SafeState", {})
  scheduled_checkpoint()
  expect(before, api.nvim_get_autocmds({}), "release observers even when WinClosed was suppressed")
end

function cases.chrome_winbar_counter_tracks_content()
  for _, mode in ipairs(modes) do
    local win = devon.win.new(mode, {
      attachment = "owned_editable",
      border = "none",
      position = "below",
      width = 50,
      height = 8,
      title = "Detail",
    })
    local winid, bufnr = assert(win:open()), win:bufnr()
    expect(1, api.nvim_buf_line_count(bufnr), mode .. " starts with one line")
    local bar = vim.wo[winid].winbar
    contains(bar, "Detail", mode .. " starts with a title")
    assert(not bar:find("%l/%L", 1, true), mode .. " starts without a counter")

    api.nvim_buf_set_lines(bufnr, 0, -1, true, row_text(20))
    api.nvim_win_set_cursor(winid, { 12, 0 })
    scheduled_checkpoint()
    local overflow = vim.wo[winid].winbar
    contains(overflow, "%l/%L", mode .. " growth adds a native counter")
    local evaluated = api.nvim_eval_statusline(overflow, { winid = winid, use_winbar = true })
    contains(evaluated.str, "12/20", mode .. " counter reflects live content")

    api.nvim_buf_set_lines(bufnr, 0, -1, true, row_text(2))
    scheduled_checkpoint()
    expect(bar, vim.wo[winid].winbar, mode .. " shrinkage restores the title-only winbar")
    win:destroy()
  end
end

function cases.chrome_winbar_and_restore()
  for _, mode in ipairs(modes) do
    local win = devon.win.new(mode, {
      attachment = "owned_editable",
      border = "none",
      position = "below",
      width = 50,
      height = 8,
    })
    local winid = assert(win:open())
    local owner = {}
    local original, replacement = "Host %% bar", "New host %% bar"
    vim.wo[winid].winbar = original
    local slots = { left = { { "50% ready", { "DevonTitle", "DevonAccent" } } } }
    local opts = { owner_token = owner, highlights = { DevonAccent = "WarningMsg" } }
    devon.chrome.apply(win, slots, opts)
    local bar = vim.wo[winid].winbar
    contains(
      bar,
      "%#WarningMsg#50%% ready",
      mode .. " escapes percent and uses the last remapped group"
    )
    assert(not bar:find("%#DevonTitle#", 1, true), mode .. " winbar uses one group per chunk")
    assert(not bar:find("v:lua", 1, true), mode .. " winbar has no Lua expression")
    local evaluated = api.nvim_eval_statusline(bar, { winid = winid, use_winbar = true }).str
    contains(evaluated, "50% ready", mode .. " shows a literal percent")
    devon.chrome.set_focus(win, false)
    scheduled_checkpoint()
    expect(bar, vim.wo[winid].winbar, mode .. " focus preserves winbar under another owner")
    devon.chrome.restore(winid, {})
    expect(bar, vim.wo[winid].winbar, mode .. " a different owner cannot restore winbar")
    devon.chrome.restore(winid, owner)
    expect(original, vim.wo[winid].winbar, mode .. " the owner restores the prior local winbar")

    devon.chrome.apply(win, slots, opts)
    vim.wo[winid].winbar = replacement
    devon.chrome.restore(winid, owner)
    expect(replacement, vim.wo[winid].winbar, mode .. " restore preserves a later caller winbar")
    win:destroy()
    devon.chrome.restore(winid, owner)
  end
end

function cases.chrome_partial_icons_inherit_host_truncation()
  devon.setup({ icons = { truncate = "~" } })
  local win = devon.win.new("float", {
    border = "none",
    width = 8,
    height = 4,
    title = "Detail title that does not fit",
    icons = { hint_sep = " / " },
  })
  local winid = assert(win:open())
  local bar = api.nvim_eval_statusline(vim.wo[winid].winbar, { winid = winid, use_winbar = true })
  contains(bar.str, "~", "partial instance icons retain the host's truncate glyph in chrome")
  win:destroy()
end

function cases.window_role_and_inherit_isolation()
  local host = api.nvim_get_current_win()
  local baseline = {
    number = true,
    relativenumber = true,
    cursorline = true,
    cursorcolumn = true,
    signcolumn = "yes:2",
    foldcolumn = "1",
    colorcolumn = "4",
    statuscolumn = " ",
    list = true,
    spell = true,
    wrap = true,
    winfixbuf = false,
  }
  for name, value in pairs(baseline) do
    vim.wo[host][name] = value
  end
  local code = code_buffer()
  for _, opts in ipairs({
    { role = "code", bufnr = code, attachment = "borrowed_readonly" },
    { role = "panel", win_opts = "inherit", attachment = "owned_display" },
  }) do
    local win =
      devon.win.new("split", vim.tbl_extend("force", opts, { position = "right", width = 28 }))
    local winid = assert(win:open())
    for name, value in pairs(baseline) do
      expect(value, vim.wo[winid][name], opts.role .. " inherits local " .. name)
    end
    devon.chrome.set_focus(win, true)
    scheduled_checkpoint()
    if opts.role == "code" then
      expect("", vim.wo[winid].winhighlight, "code role has zero focus winhighlight")
      expect(true, vim.bo[code].modifiable, "borrowed code remains caller-editable")
      expect("lua", vim.bo[code].filetype, "borrowed code keeps its filetype")
    else
      expect(true, devon.buf.record(win:bufnr()).owned, "inherit fixture displays owned scratch")
      contains(
        vim.wo[winid].winhighlight,
        "DevonTitleActive",
        "owned inherit still gets focus chrome"
      )
    end
    win:destroy()
    api.nvim_set_current_win(host)
  end
  expect({ "caller code" }, lines(code), "borrowed buffer survives teardown unchanged")
end

function cases.split_parking_and_anchor_fallback()
  local anchor = api.nvim_get_current_win()
  local win = devon.win.new("split", { position = "right", width = 26 })
  local winid = assert(win:open())
  local width, tree = api.nvim_win_get_width(winid), fn.winlayout()
  local anchor_width = api.nvim_win_get_width(anchor)
  expect(true, win:hide(), "non-last split parks")
  expect(true, win:hide(), "parking is idempotent")
  expect(winid, win:winid(), "parking preserves the public window ID")
  expect({ "leaf", anchor }, fn.winlayout(), "parking frees the split frame")
  assert(api.nvim_win_get_width(anchor) > anchor_width, "anchor reclaims parked split space")
  local parked = api.nvim_win_get_config(winid)
  assert(parked.relative ~= "" and parked.border == "none", "parked split is a borderless float")
  expect(true, parked.hide, "parked split is hidden")
  expect(false, parked.focusable, "parked split is non-focusable")
  expect(true, win:show(), "parked split restores")
  expect(winid, win:winid(), "restoration preserves the exact split window")
  expect(tree, fn.winlayout(), "split restores adjacent to its saved anchor")
  expect(width, api.nvim_win_get_width(winid), "split restores its saved size")
  win:destroy()

  local other = api.nvim_open_win(0, false, { win = anchor, split = "left" })
  api.nvim_set_current_win(anchor)
  win = devon.win.new("split", { position = "right", width = 22 })
  winid = assert(win:open())
  local tab = api.nvim_win_get_tabpage(winid)
  width = api.nvim_win_get_width(winid)
  local split_col = api.nvim_win_get_position(winid)[2]
  local columns = {
    [anchor] = api.nvim_win_get_position(anchor)[2],
    [other] = api.nvim_win_get_position(other)[2],
  }
  expect(true, win:hide(), "split parks with two ordinary siblings")
  local saved = assert(win.parked_split).anchor_win
  assert(columns[saved], "parked split saved a native ordinary sibling")
  local survivor = saved == anchor and other or anchor
  api.nvim_win_close(saved, true)
  expect({ survivor }, ordinary_windows(tab), "one ordinary sibling survives the saved anchor")
  expect(true, win:show(), "parked split falls back to the surviving ordinary sibling")
  expect(winid, win:winid(), "anchor fallback preserves the exact window ID")
  expect(tab, api.nvim_win_get_tabpage(winid), "anchor fallback stays in the original tabpage")
  local first, second = survivor, winid
  if split_col < columns[saved] then
    first, second = winid, survivor
  end
  expect(
    { "row", { { "leaf", first }, { "leaf", second } } },
    fn.winlayout(),
    "fallback restores beside the survivor in the saved direction"
  )
  expect(width, api.nvim_win_get_width(winid), "fallback restores the saved split size")
  win:destroy()
end

function cases.split_parking_sole_ordinary_noop()
  for _, tab_count in ipairs({ 1, 2 }) do
    if tab_count == 2 then
      vim.cmd.tabnew()
    end
    local anchor, tab = api.nvim_get_current_win(), api.nvim_get_current_tabpage()
    local win = devon.win.new("split", { position = "right" })
    local winid = assert(win:open())
    api.nvim_win_close(anchor, true)
    expect(tab_count, #api.nvim_list_tabpages(), "sole-split fixture tab count")
    expect({ winid }, ordinary_windows(tab), "the tab has one ordinary split")
    local config = api.nvim_win_get_config(winid)
    expect(false, win:hide(), "sole ordinary split refuses parking")
    expect(winid, win:winid(), "refused park preserves the window")
    expect(true, win:is_open(), "refused park leaves the split open")
    expect(config, api.nvim_win_get_config(winid), "refused park preserves native geometry")
    expect({ winid }, ordinary_windows(tab), "refused park leaves the ordinary topology intact")
    api.nvim_open_win(0, false, { win = winid, split = "left" })
    win:destroy()
  end
end

function cases.modal_focus_ownership()
  local other = api.nvim_get_current_win()
  local home = api.nvim_open_win(0, true, { win = other, split = "right" })
  local home_tab = api.nvim_get_current_tabpage()
  vim.cmd.tabnew()
  local elsewhere, elsewhere_tab = api.nvim_get_current_win(), api.nvim_get_current_tabpage()

  for _, method in ipairs({ "close", "destroy" }) do
    api.nvim_set_current_win(home)
    local modal = devon.win.new("float", { role = "confirm", width = 30, height = 6 })
    local winid = assert(modal:open())
    expect(winid, api.nvim_get_current_win(), "modal enters its window")
    api.nvim_set_current_win(other)
    expect(true, modal:focus(), "modal regains focus after another ordinary window")
    modal[method](modal)
    expect(home, api.nvim_get_current_win(), method .. " restores the recorded window")
    expect(home_tab, api.nvim_get_current_tabpage(), method .. " restores the recorded tabpage")
    modal:destroy()

    modal = devon.win.new("float", { role = "confirm", width = 30, height = 6 })
    winid = assert(modal:open())
    api.nvim_set_current_win(elsewhere)
    modal[method](modal)
    expect(false, api.nvim_win_is_valid(winid), method .. " closes the background modal")
    expect(elsewhere, api.nvim_get_current_win(), method .. " preserves the user's current window")
    expect(
      elsewhere_tab,
      api.nvim_get_current_tabpage(),
      method .. " preserves the user's current tabpage"
    )
    modal:destroy()
  end

  api.nvim_set_current_win(home)
  local orphan = devon.win.new("float", { role = "confirm", width = 30, height = 6 })
  local winid = assert(orphan:open())
  api.nvim_win_close(home, true)
  expect(true, api.nvim_tabpage_is_valid(home_tab), "origin tab survives origin window closure")
  expect(true, orphan:focus(), "modal still owns focus with an invalid origin window")
  orphan:destroy()
  expect(false, api.nvim_win_is_valid(winid), "invalid origin does not prevent modal teardown")
  expect(
    other,
    api.nvim_get_current_win(),
    "invalid origin leaves Neovim's surviving window focused"
  )
end

function cases.modal_close_preserves_winenter_redirect()
  local origin = new_grid(120, 40)
  local fallback = api.nvim_open_win(0, false, { win = origin, split = "right" })
  local chosen_buf = code_buffer({ "chosen by WinEnter" })
  local chosen = api.nvim_open_win(chosen_buf, false, { win = fallback, split = "right" })
  local modal = devon.win.new("float", { role = "confirm", width = 30, height = 6 })
  local winid = assert(modal:open())
  api.nvim_set_current_win(fallback)
  assert(modal:focus())

  local entered = {}
  local observer = api.nvim_create_autocmd("WinEnter", {
    callback = function()
      local id = api.nvim_get_current_win()
      entered[#entered + 1] = id
      if id == fallback then
        api.nvim_set_current_win(chosen)
      end
    end,
  })
  modal:close()
  api.nvim_del_autocmd(observer)
  expect({ fallback }, entered, "WinEnter handles the native fallback once")
  expect(false, api.nvim_win_is_valid(winid), "the modal closes physically")
  expect(chosen, api.nvim_get_current_win(), "modal close keeps the window chosen by WinEnter")
  modal:destroy()
end

function cases.modal_split_close_preserves_winenter_redirect()
  for _, scenario in ipairs({
    { origin = "other" },
    { origin = "tab" },
    { origin = "other", redirect = "different" },
    { origin = "other", redirect = "same" },
    { origin = "other", redirect = "same", alternate = "host" },
    { origin = "fallback", redirect = "same" },
    { origin = "tab", redirect = "same" },
  }) do
    local host = new_grid(120, 40)
    local fallback = api.nvim_open_win(0, false, { win = host, split = "right" })
    local chosen_buf = scenario.redirect == "different" and code_buffer() or 0
    local chosen = api.nvim_open_win(chosen_buf, false, { win = fallback, split = "above" })
    if scenario.origin == "fallback" then
      api.nvim_set_current_win(fallback)
    elseif scenario.origin == "tab" then
      vim.cmd.tabnew()
    end
    local origin = api.nvim_get_current_win()
    local modal = devon.win.new("split", {
      role = "confirm",
      win = fallback,
      position = "below",
      height = 6,
      enter = false,
    })
    local id = assert(modal:open())
    api.nvim_set_current_win(scenario.alternate == "host" and host or fallback)
    assert(modal:focus())

    local first_entered
    local observer = api.nvim_create_autocmd("WinEnter", {
      callback = function()
        local current = api.nvim_get_current_win()
        first_entered = first_entered or current
        if scenario.redirect and current == fallback then
          api.nvim_set_current_win(chosen)
        end
      end,
    })
    modal:close()
    api.nvim_del_autocmd(observer)
    expect(fallback, first_entered, "split closure first enters Neovim's native fallback")
    expect(false, api.nvim_win_is_valid(id), "the modal split closes physically")
    expect(
      scenario.redirect and chosen or origin,
      api.nvim_get_current_win(),
      scenario.redirect and "split closure preserves the WinEnter redirect"
        or "split closure restores the modal origin"
    )
    modal:destroy()
    if scenario.origin == "tab" then
      vim.cmd.tabonly()
    end
  end
end

function cases.modal_split_close_uses_preferences_changed_by_winclosed()
  for _, direction in ipairs({
    { sibling = "right", modal = "left", option = "splitright", size = { width = 20 } },
    { sibling = "below", modal = "above", option = "splitbelow", size = { height = 6 } },
  }) do
    for _, redirect in ipairs({ false, true }) do
      local first = new_grid(120, 40)
      local last = api.nvim_open_win(0, false, { win = first, split = direction.sibling })
      vim.cmd.tabnew()
      local origin = api.nvim_get_current_win()
      vim.o[direction.option] = false
      local modal = devon.win.new(
        "split",
        vim.tbl_extend("force", direction.size, {
          role = "confirm",
          win = last,
          position = direction.modal,
          enter = false,
        })
      )
      local id = assert(modal:open())
      api.nvim_set_current_win(last)
      assert(modal:focus())
      api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(id),
        once = true,
        callback = function()
          vim.o[direction.option] = true
        end,
      })
      local entered
      local observer = api.nvim_create_autocmd("WinEnter", {
        callback = function()
          if not entered then
            entered = api.nvim_get_current_win()
            if redirect then
              api.nvim_set_current_win(last)
            end
          end
        end,
      })
      modal:close()
      api.nvim_del_autocmd(observer)
      expect(first, entered, "the updated split preference chooses the first native sibling")
      expect(
        redirect and last or origin,
        api.nvim_get_current_win(),
        "modal closure respects the caller's redirect or restores its original window"
      )
      modal:destroy()
    end
  end
end

function cases.window_buffer_swaps()
  local win = devon.win.new("float", { border = "single", width = 40, height = 8 })
  local winid, owned = assert(win:open()), win:bufnr()
  devon.chrome.set_focus(win, true)
  scheduled_checkpoint()
  expect(true, vim.wo[winid].winfixbuf, "owned UI buffer starts pinned")
  contains(vim.wo[winid].winhighlight, "DevonBorderActive", "owned UI buffer has focus styling")

  local borrowed = code_buffer({ "borrowed" })
  expect(
    true,
    win:set_buf(borrowed, { attachment = "borrowed_readonly" }),
    "owned to borrowed swap succeeds"
  )
  expect(borrowed, win:bufnr(), "handle reports borrowed buffer")
  expect(borrowed, api.nvim_win_get_buf(winid), "native window shows borrowed buffer")
  expect(winid, win:winid(), "swap preserves window identity")
  expect(false, vim.wo[winid].winfixbuf, "borrowed code releases the UI pin")
  expect("", vim.wo[winid].winhighlight, "borrowed code releases focus styling")
  expect(
    true,
    win:set_buf(owned, { attachment = "owned_display" }),
    "borrowed to owned swap succeeds"
  )
  scheduled_checkpoint()
  expect(owned, api.nvim_win_get_buf(winid), "native window shows original owned buffer")
  expect(owned, win:bufnr(), "handle reports the original owned buffer")
  expect(true, vim.wo[winid].winfixbuf, "owned swap restores the UI pin")
  contains(vim.wo[winid].winhighlight, "DevonBorder", "owned swap restores focus styling")
  win:destroy()
  expect(false, api.nvim_buf_is_valid(owned), "owned buffer is deleted on destroy")
  expect({ "borrowed" }, lines(borrowed), "borrowed buffer survives the round trip unchanged")

  local code = devon.win.new("split", {
    bufnr = borrowed,
    attachment = "borrowed_readonly",
    role = "code",
    win_opts = "inherit",
    position = "right",
  })
  winid = assert(code:open())
  vim.wo[winid].winfixbuf = true
  local alternate = code_buffer({ "alternate" })
  expect(
    false,
    code:set_buf(alternate, { attachment = "borrowed_readonly" }),
    "user-pinned swap is refused"
  )
  expect(borrowed, code:bufnr(), "refusal preserves the handle's buffer")
  expect(borrowed, api.nvim_win_get_buf(winid), "refusal preserves the native buffer")
  expect(true, vim.wo[winid].winfixbuf, "refusal preserves the user pin")
  expect(nil, devon.buf.record(alternate), "refusal leaves no attachment grant")
  code:destroy()
end

function cases.window_bufenter_redirect()
  local win = devon.win.new("float", { border = "single", width = 40, height = 8 })
  local winid, original = assert(win:open()), win:bufnr()
  devon.chrome.set_focus(win, true)
  local requested = devon.buf.create_scratch({ attachment = "owned_display" })
  local redirected = code_buffer({ "redirected" })
  local redirects = 0
  api.nvim_create_autocmd("BufEnter", {
    buffer = requested,
    once = true,
    callback = function()
      redirects = redirects + 1
      api.nvim_win_set_buf(winid, redirected)
    end,
  })

  expect(
    false,
    win:set_buf(requested, { attachment = "owned_display" }),
    "redirected swap cannot report success"
  )
  scheduled_checkpoint()
  expect(1, redirects, "BufEnter redirected the attempted swap")
  expect(winid, win:winid(), "redirect preserves the native window")
  expect(redirected, api.nvim_win_get_buf(winid), "redirected buffer remains visible")
  assert(win:bufnr() ~= requested, "handle does not adopt the rejected target")
  expect(false, vim.wo[winid].winfixbuf, "redirected caller buffer receives no Devon pin")
  expect("", vim.wo[winid].winhighlight, "redirected caller buffer receives no focus chrome")
  expect(true, vim.bo[redirected].modifiable, "redirected buffer remains editable")
  expect(
    true,
    win:set_buf(original, { attachment = "owned_display" }),
    "an owned swap still works after redirect"
  )
  expect(original, api.nvim_win_get_buf(winid), "the original buffer is shown again")
  expect(true, vim.wo[winid].winfixbuf, "a verified owned buffer regains its pin")
  win:destroy()
  devon.buf.destroy(requested)
  expect({ "redirected" }, lines(redirected), "redirected caller buffer survives teardown")
end

function cases.window_borrowed_split_grants()
  local original, replacement = code_buffer(), code_buffer({ "replacement code" })
  local win = devon.win.new("split", { bufnr = original, attachment = "borrowed_readonly" })
  local winid = assert(win:open())
  local record = assert(devon.buf.record(original), "open split registers a borrow")
  expect("borrowed_readonly", record.mode, "the standalone split is a Layer 0 borrower")
  expect(1, #vim.tbl_keys(record.borrow_tokens), "the standalone split owns one borrow token")
  expect_error("rendering into a borrowed split", function()
    devon.render.apply(original, api.nvim_create_namespace(""), {
      lines = { { text = "replacement", spans = {} } },
    })
  end, "does not allow render text writes")
  expect({ "caller code" }, lines(original), "denied render preserves caller text")

  local actions = devon.actions.attach(original, {
    { key = "zX", desc = "Run caller action", fn = function() end },
  }, { winid = winid })
  expect(1, mapping(original, "zX").buffer, "caller action is installed on the split")
  expect({}, mapping(original, "g?"), "the borrow record suppresses default help")
  actions:detach()

  expect(true, win:set_buf(replacement, { attachment = "borrowed_readonly" }), "swap succeeds")
  expect(nil, devon.buf.record(original), "swap releases the original borrow")
  expect("borrowed_readonly", devon.buf.record(replacement).mode, "swap acquires a new borrow")
  win:close()
  expect(nil, devon.buf.record(replacement), "reversible close releases the borrow")
  assert(win:open())
  expect("borrowed_readonly", devon.buf.record(replacement).mode, "reopen acquires a fresh borrow")
  win:destroy()
  expect(nil, devon.buf.record(replacement), "destroy releases the reopened borrow")
  expect({ "replacement code" }, lines(replacement), "destroy preserves the caller buffer")
end

function cases.window_observes_native_buffer_switches()
  local original, replacement = code_buffer(), code_buffer({ "native replacement" })
  local win = devon.win.new("split", { bufnr = original, role = "code" })
  local id = assert(win:open())
  vim.cmd.buffer(replacement)
  expect(id, win:winid(), "native switch keeps the window")
  expect(replacement, win:bufnr(), "native switch immediately updates the handle")
  expect(nil, devon.buf.record(original), "native switch releases the old buffer")
  expect_readonly_borrow(replacement)

  expect(true, win:set_buf(original, { role = "code" }), "set_buf works after a native switch")
  expect(nil, devon.buf.record(replacement), "set_buf releases the native target")
  vim.cmd.buffer(replacement)
  win:close()
  expect(nil, devon.buf.record(original), "native switch releases the original grant again")
  expect(nil, devon.buf.record(replacement), "close releases the native target")
  assert(win:open())
  win:destroy()
  expect(nil, devon.buf.record(replacement), "destroy releases the reopened native target")

  local editable = devon.win.new("split", {
    attachment = "owned_editable",
    title = "Editable",
    win_opts = { winfixbuf = false, number = true, wrap = false },
  })
  id = assert(editable:open())
  local owned = editable:bufnr()
  expect(true, vim.bo[owned].modifiable, "open unlocks the editable buffer")
  expect(true, vim.wo[id].number, "the editor window applies the requested option")
  vim.wo[id].wrap = true
  vim.cmd.buffer(replacement)
  expect(false, vim.bo[owned].modifiable, "native switch locks the released editable buffer")
  expect(false, vim.wo[id].number, "native switch releases window options")
  expect("", vim.wo[id].winbar, "native switch releases Devon chrome")
  expect(true, vim.wo[id].wrap, "native switch preserves the caller's option change")
  expect_readonly_borrow(replacement)
  editable:destroy()
  expect(nil, devon.buf.record(replacement), "destroy releases the borrowed caller buffer")
end

function cases.window_shared_owned_editable_attachment()
  new_grid(120, 40)
  local shared = devon.buf.create_scratch({ attachment = "owned_editable" })
  local first = devon.win.new("split", { bufnr = shared, position = "right", width = 20 })
  local second = devon.win.new("float", { bufnr = shared })
  expect(false, vim.bo[shared].modifiable, "unmounted editable scratch starts locked")
  assert(first:open())
  local survivor = assert(second:open())
  expect(true, vim.bo[shared].modifiable, "windows derive the editable attachment and unlock it")
  first:close()
  expect(survivor, second:winid(), "the other window stays open")
  expect(true, vim.bo[shared].modifiable, "the surviving window keeps editing enabled")
  second:close()
  expect(false, vim.bo[shared].modifiable, "closing the last window locks the scratch")
  first:destroy()
  second:destroy()
  expect(true, api.nvim_buf_is_valid(shared), "the scratch remains with the caller")
  devon.buf.destroy(shared)

  for _, mode in ipairs({ "float", "split" }) do
    local owner = devon.win.new(mode, { client = "A", attachment = "owned_editable" })
    assert(owner:open())
    local b = owner:bufnr()
    local editor = devon.win.new("float", { client = "B", bufnr = b, enter = false })
    local w = assert(editor:open())
    api.nvim_buf_set_lines(b, 0, -1, true, { "draft" })
    devon.close_all({ client = "A" })
    assert(api.nvim_win_is_valid(w) and api.nvim_win_get_buf(w) == b, mode)
    assert(vim.bo[b].modifiable)
    editor:close()
    assert(not vim.bo[b].modifiable)
    assert(editor:open() and vim.bo[b].modifiable)
    expect({ "draft" }, api.nvim_buf_get_lines(b, 0, -1, true), "reopened draft")
    editor:destroy()
    assert(not api.nvim_buf_is_valid(b))
  end
end

function cases.window_hidden_user_pin_refuses_swap()
  for _, mode in ipairs(modes) do
    local original, replacement = code_buffer(), code_buffer({ "replacement code" })
    local win = devon.win.new(mode, { bufnr = original, role = "code", position = "right" })
    local winid = assert(win:open())
    vim.wo[winid].winfixbuf = true
    expect(true, win:hide(), mode .. " hides its pinned window")
    local config = api.nvim_win_get_config(winid)
    expect(true, config.hide, mode .. " window is natively hidden")
    expect(
      false,
      win:set_buf(replacement, { attachment = "borrowed_readonly" }),
      mode .. " refuses a user-pinned swap while hidden"
    )
    expect(winid, win:winid(), mode .. " keeps the hidden window ID")
    expect(config, api.nvim_win_get_config(winid), mode .. " preserves the hidden geometry")
    expect(original, win:bufnr(), mode .. " preserves the handle buffer")
    expect(original, api.nvim_win_get_buf(winid), mode .. " preserves the live buffer")
    expect(true, vim.wo[winid].winfixbuf, mode .. " keeps the user's pin")
    expect(nil, devon.buf.record(replacement), mode .. " leaves no borrow on a refused swap")
    expect(true, win:show(), mode .. " can show its original window again")
    win:destroy()
  end
end

function cases.window_rejects_forbidden_options()
  local host = api.nvim_get_current_win()
  for _, mode in ipairs(modes) do
    for _, sample in ipairs({
      { opts = { winbl = 37 }, reason = "winblend" },
      { opts = { statuscolumn = "%!v:lua.foo()" }, reason = "Lua callbacks in statuscolumn" },
    }) do
      local win = devon.win.new(mode, { win_opts = sample.opts })
      expect_error(mode .. " rejects forbidden window options", function()
        win:open()
      end, sample.reason)
      expect(nil, win:winid(), mode .. " publishes no window for a rejected option")
      expect({ host }, api.nvim_list_wins(), mode .. " preserves the host window")
      win:destroy()
    end
  end
end

-- T020, Scenario A: a standalone two-pane console.

local function console(mode, overrides)
  local closes = 0
  local spec = vim.tbl_extend("force", {
    mode = mode,
    panes = { { name = "primary" }, { name = "detail", role = "detail" } },
    on_close = function()
      closes = closes + 1
    end,
  }, overrides or {})
  local layout = devon.layout.new(spec)
  return layout, function()
    return closes
  end
end

local function detail_widget()
  local ns = api.nvim_create_namespace("")
  local calls = { attach = 0, dispose = 0, detach = 0, resize = 0, destroy = 0 }
  local widget = {}
  local binding

  function widget:attach(ctx)
    assert(self == widget, "layout reattaches the original widget object")
    calls.attach = calls.attach + 1
    binding = ctx
    expect("detail", ctx.pane, "attachment context names the pane")
    if ctx.winid then
      expect(ctx.bufnr, api.nvim_win_get_buf(ctx.winid), "attachment context uses a live binding")
    end
    expect(
      nil,
      devon.buf.record(ctx.bufnr).text_writer,
      "caller widget gets an unclaimed writer grant"
    )
    local tok = devon.buf.attach(ctx.bufnr, "owned_display", { ns = ns })
    ctx.on_dispose(function()
      calls.dispose = calls.dispose + 1
      devon.buf.detach(ctx.bufnr, tok)
    end)
    devon.render.apply(ctx.bufnr, ns, {
      lines = { { text = "detail-gen:" .. tostring(ctx.generation), spans = {}, id = "sentinel" } },
    })
  end

  function widget:detach()
    assert(self == widget, "layout detaches the original widget object")
    expect(
      nil,
      devon.buf.record(binding.bufnr).text_writer,
      "dispose releases the writer before detach"
    )
    calls.detach = calls.detach + 1
    binding = nil
  end

  function widget:on_resize(ctx)
    assert(self == widget, "layout resizes the original widget object")
    expect(binding.bufnr, ctx.bufnr, "resize keeps the binding's buffer")
    expect(binding.winid, ctx.winid, "resize keeps the binding's window")
    expect(binding.generation, ctx.generation, "resize keeps the attachment generation")
    calls.resize = calls.resize + 1
  end

  function widget:destroy()
    assert(self == widget, "layout destroys the original widget object")
    calls.destroy = calls.destroy + 1
  end

  return widget, calls
end

local function open_pair(layout)
  expect(true, layout:open(), "two-pane layout opens")
  expect(true, layout:is_open(), "layout is publicly open")
  local primary = assert(layout:winid("primary"), "primary pane has a native window")
  local detail = assert(layout:winid("detail"), "detail pane has a native window")
  assert(primary ~= detail, "two visible panes have distinct window IDs")
  return primary, detail
end

local function expect_closed_layout(layout)
  expect(false, layout:is_open(), "layout publishes closed state")
  for _, name in ipairs({ "primary", "detail" }) do
    expect(nil, layout:winid(name), "layout clears " .. name .. " winid")
    expect(nil, layout:pane(name):winid(), "pane clears " .. name .. " winid")
  end
end

function cases.layout_cancel_second_allocation()
  local widget, calls = detail_widget()
  local host = api.nvim_get_current_win()
  local allocated = {}
  local id = api.nvim_create_autocmd("FileType", {
    pattern = "devoncase",
    callback = function(ev)
      allocated[#allocated + 1] = ev.buf
      if #allocated == 2 then
        devon.close_all({ client = "building" })
      end
    end,
  })
  local ok = pcall(devon.layout.new, {
    client = "building",
    panes = {
      { name = "primary", filetype = "devoncase" },
      { name = "detail", filetype = "devoncase", widget = widget },
    },
  })
  api.nvim_del_autocmd(id)
  expect(2, #allocated)
  expect(false, ok, "cleanup while creating the second pane cancels the layout")
  for _, bufnr in ipairs(allocated) do
    assert(not api.nvim_buf_is_valid(bufnr))
  end
  devon.close_all({ client = "building" })
  expect(host, api.nvim_get_current_win())
  expect(0, calls.attach)
  expect(0, calls.destroy, "an aborted constructor never took ownership of the widget")
end

function cases.layout_reversible_close_and_widget()
  for _, mode in ipairs(modes) do
    for _, mapped in ipairs({ false, true }) do
      new_grid(120, 40)
      local widget, calls = detail_widget()
      local layout, closes = console(mode, {
        client = "spike-demo",
        panes = {
          { name = "primary", attachment = "owned_editable" },
          { name = "detail", widget = widget },
        },
      })
      local primary, detail = open_pair(layout)
      local pane = layout:pane("detail")
      local primary_buf, detail_buf = layout:pane("primary"):bufnr(), pane:bufnr()
      expect({ "detail-gen:1" }, lines(detail_buf), "initial widget render owns the pane writer")
      expect(true, layout:open(), "layout open is idempotent")
      expect(
        { primary, detail },
        { layout:winid("primary"), pane:winid() },
        "idempotent layout open retains the native windows"
      )
      expect(1, calls.attach, "initial widget attachment runs once")
      expect(true, vim.bo[primary_buf].modifiable, "open layout unlocks its editable pane")

      if mapped then
        assert(layout:focus("detail"))
        keys("q")
        scheduled_checkpoint()
      else
        layout:close()
      end
      expect_closed_layout(layout)
      expect(1, closes(), "reversible close emits on_close once")
      expect(false, api.nvim_win_is_valid(primary), "primary closes physically")
      expect(false, api.nvim_win_is_valid(detail), "detail closes physically")
      expect(false, vim.bo[primary_buf].modifiable, "reversible close locks the editable pane")
      expect({ "detail-gen:1" }, lines(detail_buf), "reversible close retains the rendered buffer")
      expect(1, calls.dispose, "reversible close releases the widget grant once")
      expect(1, calls.detach, "reversible close detaches once")
      expect(0, calls.destroy, "reversible close retains the widget")

      open_pair(layout)
      expect(detail_buf, pane:bufnr(), "reopen retains the detail buffer")
      expect(primary_buf, layout:pane("primary"):bufnr(), "reopen retains the primary buffer")
      expect(
        { "detail-gen:2" },
        lines(detail_buf),
        "the original widget renders with the next generation"
      )
      expect(2, calls.attach, "reopen attaches the same widget once more")
      expect(1, closes(), "reopen emits no on_close")
      expect(true, vim.bo[primary_buf].modifiable, "reopen unlocks the editable pane")
      layout:close()
      expect(2, closes(), "second reversible close emits one more on_close")

      if mapped then
        local other = devon.win.new("float", { client = "another-client" })
        assert(other:open())
        local other_buf = other:bufnr()
        other:close()
        devon.close_all({ client = "spike-demo" })
        expect(
          true,
          api.nvim_buf_is_valid(other_buf),
          "client close leaves the other client's buffer intact"
        )
        other:destroy()
      else
        layout:destroy()
      end
      scheduled_checkpoint()
      expect(2, calls.dispose, "each binding releases its writer grant once")
      expect(2, calls.detach, "each binding detaches once")
      expect(1, calls.destroy, "permanent disposal destroys the widget once")
      expect(
        false,
        api.nvim_buf_is_valid(primary_buf),
        "permanent disposal deletes the closed primary buffer"
      )
      expect(
        false,
        api.nvim_buf_is_valid(detail_buf),
        "permanent disposal deletes the closed detail buffer"
      )
      layout:destroy()
      expect(1, calls.destroy, "repeated destroy does not revisit a disposed widget")
      expect(2, closes(), "disposing a closed layout does not emit on_close")
    end
  end
end

function cases.layout_attach_swaps_the_live_buffer()
  for _, mode in ipairs(modes) do
    new_grid(120, 40)
    local borrowed = code_buffer({ "attached code" })
    local pane, scratch
    local attached, disposed = {}, {}
    local widget = {
      attach = function(_, ctx)
        attached[#attached + 1] = ctx.bufnr
        expect(ctx.bufnr, api.nvim_win_get_buf(ctx.winid), "attach sees the live buffer")
        ctx.on_dispose(function()
          disposed[#disposed + 1] = ctx.bufnr
        end)
        if ctx.bufnr == scratch then
          expect(
            true,
            pane:set_buf(borrowed, { attachment = "borrowed_readonly" }),
            "widget can swap its pane buffer during attach"
          )
        end
      end,
      detach = function() end,
      destroy = function() end,
    }
    local layout, closes =
      console(mode, { close_keys = { "q" }, panes = { { name = "primary", widget = widget } } })
    pane = layout:pane("primary")
    scratch = pane:bufnr()
    expect(true, layout:open(), mode .. " opens after an attach-time buffer swap")
    local id = assert(pane:winid())
    expect({ scratch, borrowed }, attached, "widget reattaches to the actual buffer")
    expect({ scratch }, disposed, "the original attachment is disposed")
    expect(borrowed, pane:bufnr(), "pane reports the buffer swapped in during attach")
    expect(borrowed, api.nvim_win_get_buf(id), "native window uses the swapped buffer")
    expect("borrowed_readonly", devon.buf.record(borrowed).mode, "swapped buffer gets a borrow")
    expect({}, mapping(scratch, "q"), "the original scratch buffer has no close mapping")
    expect(1, mapping(borrowed, "q").buffer, "the swapped buffer has the close mapping")
    expect({}, mapping(borrowed, "g?"), "the borrowed buffer skips the default help mapping")
    keys("q")
    expect(false, layout:is_open(), "q on the swapped buffer closes the layout")
    expect(1, closes(), "mapped close emits one on_close")
    expect(nil, devon.buf.record(borrowed), "close releases the swapped buffer's borrow")

    assert(layout:open())
    id = assert(pane:winid())
    local requested, redirected = code_buffer(), code_buffer({ "BufEnter target" })
    api.nvim_create_autocmd("BufEnter", {
      buffer = requested,
      once = true,
      callback = function()
        api.nvim_win_set_buf(id, redirected)
      end,
    })
    expect(
      false,
      pane:set_buf(requested, { attachment = "borrowed_readonly" }),
      "a redirected swap does not report success"
    )
    expect(redirected, pane:bufnr(), "pane tracks the actual BufEnter target")
    expect(redirected, api.nvim_win_get_buf(id), "native window keeps the BufEnter target")
    expect(redirected, attached[#attached], "widget context follows the redirect")
    expect({}, mapping(borrowed, "q"), "redirect removes the old buffer's close mapping")
    expect({}, mapping(requested, "q"), "the rejected target never gets a close mapping")
    expect(1, mapping(redirected, "q").buffer, "q follows the redirected binding")
    expect("borrowed_readonly", devon.buf.record(redirected).mode, "redirect acquires a borrow")
    keys("q")
    expect(false, layout:is_open(), "q on the redirected buffer still closes the layout")
    expect(2, closes(), "second mapped close emits once")
    layout:destroy()
    expect(false, api.nvim_buf_is_valid(scratch), "destroy reclaims the original scratch")
  end
end

function cases.layout_observes_native_buffer_switches()
  new_grid(120, 40)
  local original, replacement = code_buffer(), code_buffer({ "new pane buffer" })
  local attached, disposed, actions = {}, {}, {}
  local pane, switch_on_resize
  local widget = {
    attach = function(_, ctx)
      attached[#attached + 1] = ctx.bufnr
      expect(ctx.bufnr, api.nvim_win_get_buf(ctx.winid), "widget attaches to the live pane buffer")
      ctx.on_dispose(function()
        disposed[#disposed + 1] = ctx.bufnr
      end)
    end,
    on_resize = function()
      if switch_on_resize then
        switch_on_resize = false
        local count = #attached
        vim.cmd.buffer(replacement)
        expect(replacement, pane:bufnr(), "the native switch publishes the buffer during resize")
        expect(count, #attached, "the widget finishes resizing before its context is replaced")
      end
    end,
    detach = function() end,
    destroy = function() end,
  }
  local layout = console("split", {
    panes = {
      {
        name = "primary",
        role = "code",
        bufnr = original,
        widget = widget,
        actions = {
          {
            key = "zX",
            fn = function(ctx)
              actions[#actions + 1] = ctx.bufnr
            end,
          },
        },
      },
      { name = "detail" },
    },
  })
  local id = open_pair(layout)
  pane = layout:pane("primary")
  expect(id, api.nvim_get_current_win(), "the borrowed pane is focused")
  vim.cmd.buffer(replacement)
  expect(replacement, pane:bufnr(), "pane immediately reports the native buffer target")
  expect({ original, replacement }, attached, "widget immediately attaches to the target")
  expect({ original }, disposed, "native switch disposes the old widget context")
  expect(nil, devon.buf.record(original), "native switch releases both old borrow grants")
  expect_readonly_borrow(replacement)
  expect({}, mapping(original, "zX"), "native switch removes the old action mapping")
  keys("zX")
  expect({ replacement }, actions, "the new mapping dispatches with the target buffer")
  expect(true, pane:set_buf(original, { role = "code" }), "explicit swap works after native switch")
  expect(nil, devon.buf.record(replacement), "explicit swap releases the native target")
  switch_on_resize = true
  api.nvim_exec_autocmds("VimResized", { modeline = false })
  scheduled_checkpoint()
  expect(false, switch_on_resize, "the resize hook ran")
  expect({ original, replacement, original, replacement }, attached, "resize rebinds the widget")
  layout:close()
  expect(nil, devon.buf.record(original), "close retains no borrow on the original buffer")
  expect(nil, devon.buf.record(replacement), "close releases both target borrow grants")
  expect({}, mapping(replacement, "zX"), "close removes the target mapping")
  assert(layout:open())
  layout:destroy()
  expect(nil, devon.buf.record(replacement), "destroy releases the reopened native target")
end

function cases.native_bufwinenter_redirect_guards_the_final_buffer()
  for _, pane in ipairs({ false, true }) do
    new_grid(120, 40)
    local original, requested, final = code_buffer(), code_buffer(), code_buffer()
    local attached, dispatched
    local root, handle
    if pane then
      root = console("split", {
        panes = {
          {
            name = "primary",
            role = "code",
            bufnr = original,
            widget = {
              attach = function(_, ctx)
                attached = ctx.bufnr
              end,
              detach = function() end,
              destroy = function() end,
            },
            actions = {
              {
                key = "zX",
                fn = function(ctx)
                  dispatched = ctx.bufnr
                end,
              },
            },
          },
          { name = "detail" },
        },
      })
      handle = root:pane("primary")
    else
      root = devon.win.new("split", { bufnr = original, role = "code" })
      handle = root
    end
    assert(root:open())
    local id = assert(handle:winid())
    api.nvim_create_autocmd("BufWinEnter", {
      buffer = requested,
      once = true,
      callback = function()
        api.nvim_win_set_buf(id, final)
        expect_render_denied(final, "does not allow render text writes")
      end,
    })
    vim.cmd.buffer(requested)
    expect(final, api.nvim_win_get_buf(id), "the non-nested callback selects the final buffer")
    expect_readonly_borrow(final)
    expect(nil, devon.buf.record(original), "the original borrow is released")
    expect(nil, devon.buf.record(requested), "the intermediate borrow is released")
    if pane then
      expect(final, attached, "the widget follows the redirect synchronously")
      expect({}, mapping(original, "zX"), "the original action is removed")
      expect({}, mapping(requested, "zX"), "the intermediate action is removed")
      keys("zX")
      expect(final, dispatched, "the final buffer dispatches the pane action")
    end
    expect(final, handle:bufnr(), "the handle reports the final buffer")
    root:destroy()
    expect(nil, devon.buf.record(final), "destroy releases the final borrow")
  end
end

function cases.native_code_binding_preserves_a_managed_buffer_writer()
  for _, pane in ipairs({ false, true }) do
    for _, mode in ipairs({ "owned_display", "lent_display" }) do
      new_grid(120, 40)
      local original = code_buffer()
      local owned = mode == "owned_display"
      local managed = owned and devon.buf.create_scratch({ attachment = mode }) or code_buffer()
      local ns = api.nvim_create_namespace("")
      local writer = devon.buf.attach(managed, mode, { ns = ns })
      local root, handle
      if pane then
        root = console("split", {
          panes = { { name = "primary", bufnr = original, role = "code" }, { name = "detail" } },
        })
        handle = root:pane("primary")
      else
        root = devon.win.new("split", { bufnr = original, role = "code" })
        handle = root
      end
      assert(root:open())
      vim.cmd.buffer(managed)
      expect(managed, handle:bufnr(), "the code view adopts the managed buffer")
      expect(nil, devon.buf.record(original), "adopting the target releases the original borrow")
      expect_render_denied(managed, "render namespace is not the buffer's text writer")
      devon.render.apply(managed, ns, { lines = { { text = "writer still renders" } } })
      expect({ "writer still renders" }, lines(managed), "the existing writer remains authorized")
      vim.bo[managed].modified = false
      vim.cmd.buffer(original)
      expect({}, devon.buf.record(managed).decor_ns, "switching away releases the code guard")
      vim.cmd.buffer(managed)
      root:close()
      expect({}, devon.buf.record(managed).decor_ns, "closing releases the code guard")

      assert(root:open())
      expect(managed, handle:bufnr(), "the code view reopens on the managed buffer")
      local id = assert(handle:winid())
      expect(false, vim.wo[id].winfixbuf, "reopening preserves the unpinned code view")
      expect("", vim.wo[id].winhighlight, "reopening preserves code highlight isolation")
      expect(true, writer == devon.buf.record(managed).writer_token, "reopen preserves the writer")
      if owned then
        root:destroy()
        expect(
          true,
          writer == devon.buf.record(managed).writer_token,
          "destroy preserves the writer"
        )
        devon.buf.destroy(managed)
      else
        devon.buf.detach(managed, writer)
        expect_render_denied(managed, "does not allow render text writes")
        root:close()
        expect(nil, devon.buf.record(managed), "closing releases the decoration-only guard")
        assert(root:open())
        expect_readonly_borrow(managed)
        root:destroy()
        expect(nil, devon.buf.record(managed), "destroy releases the reopened borrow")
      end
    end
  end
end

function cases.destroy_during_window_close()
  for _, mode in ipairs(modes) do
    for _, route in ipairs({ "regular", "cleanup", "retry", "callback" }) do
      local closes, releases = 0, 0
      local win = devon.win.new(mode, {
        client = "A",
        enter = false,
        on_close = function()
          closes = closes + 1
          if route == "callback" then
            error("first close error")
          end
        end,
      })
      local w = assert(win:open())
      local b = win:bufnr()
      api.nvim_create_autocmd("BufWipeout", {
        buffer = b,
        callback = function()
          releases = releases + 1
        end,
      })
      if route == "regular" then
        win:close()
        assert(win:open() and win:bufnr() == b)
        win:destroy()
        expect(2, closes, "ordinary close permits a second open")
      else
        local cleaned, err
        api.nvim_create_autocmd("WinClosed", {
          pattern = tostring(w),
          once = true,
          callback = function()
            cleaned, err = pcall(devon.close_all, { client = "A" })
          end,
        })
        if route == "retry" or route == "callback" then
          with_replacement(api, "nvim_buf_delete", function(orig)
            return function(id, ...)
              if id == b then
                error("deletion refused")
              end
              return orig(id, ...)
            end
          end, function()
            expect_error("deferred cleanup surfaces first error", function()
              win:close()
            end, route == "callback" and "first close error" or "deletion refused")
          end)
          assert(api.nvim_buf_is_valid(b) and win.registry_id)
        else
          win:close()
          assert(not api.nvim_buf_is_valid(b), "cleanup lost during " .. mode .. " close")
        end
        assert(cleaned, err)
        devon.close_all({ client = "A" })
        expect(1, closes, "close callback delivered once")
      end
      expect("destroyed", win.state, "pending client cleanup finishes")
      expect_error("cannot reopen after cleanup", function()
        win:open()
      end, "destroyed")
      devon.close_all({ client = "A" })
      win:destroy()
      expect(1, releases, "only one final release")
      assert(not api.nvim_buf_is_valid(b))
    end
  end
end

function cases.layout_destroy_retries_vetoed_wipeout()
  for _, retry in ipairs({ "destroy", "close_all" }) do
    local host = new_grid(120, 40)
    local widget, calls = detail_widget()
    local client = "wipe-" .. retry
    local layout, closes = console("float", {
      client = client,
      panes = { { name = "primary" }, { name = "detail", widget = widget } },
    })
    open_pair(layout)
    local other = layout:pane("primary"):bufnr()
    local vetoed = layout:pane("detail"):bufnr()
    api.nvim_create_autocmd("BufWipeout", {
      buffer = vetoed,
      once = true,
      command = "throw 'test pane wipe veto'",
    })

    local failure
    -- Let Neovim unwind the Vimscript exception before retrying in Lua.
    expect_error("native BufWipeout veto runs during destroy", function()
      api.nvim_win_call(host, function()
        failure = expect_error("destroy surfaces the buffer deletion failure", function()
          layout:destroy()
        end, "failed to delete owned buffer")
      end)
    end, "test pane wipe veto")
    assert(failure, "destroy returned an error before Neovim unwound the veto")
    expect_closed_layout(layout)
    expect({ host }, api.nvim_list_wins(), "failed deletion leaves no layout windows")
    expect(true, api.nvim_buf_is_valid(vetoed), "vetoed buffer remains available for retry")
    expect(false, api.nvim_buf_is_valid(other), "destroy still deletes the other owned buffer")
    expect(1, calls.destroy, "the widget is destroyed once before retry")
    expect(1, closes(), "first destroy closes the layout once")
    expect(false, layout:open(), "partially disposed layout cannot reopen")

    if retry == "close_all" then
      devon.close_all({ client = client })
    else
      layout:destroy()
    end
    expect(false, api.nvim_buf_is_valid(vetoed), retry .. " reclaims the vetoed buffer")
    expect_error("layout is fully destroyed after retry", function()
      layout:open()
    end, "destroyed")
    expect(1, calls.destroy, "retry never calls widget destroy again")
    expect(1, closes(), "retry never emits a second on_close")
  end
end

local function external_close(layout, primary, detail, mapped)
  api.nvim_set_current_win(primary)
  if mapped then
    keys("<C-w>c")
  else
    vim.cmd.close()
  end
  expect_closed_layout(layout)
  expect(false, api.nvim_win_is_valid(primary), "external command closes the requested window")
  expect(true, api.nvim_win_is_valid(detail), "sibling cleanup is still deferred")
end

function cases.layout_external_close()
  for _, mode in ipairs(modes) do
    for _, mapped in ipairs({ false, true }) do
      new_grid(120, 40)
      local layout, closes = console(mode)
      local primary, detail = open_pair(layout)
      local detail_buf = layout:pane("detail"):bufnr()
      external_close(layout, primary, detail, mapped)
      scheduled_checkpoint()
      expect(false, api.nvim_win_is_valid(detail), "deferred close retires the sibling")
      expect_closed_layout(layout)
      expect(1, closes(), "the external close emits on_close once")
      expect(true, api.nvim_buf_is_valid(detail_buf), "external close retains the sibling buffer")
      open_pair(layout)
      expect(detail_buf, layout:pane("detail"):bufnr(), "reopen uses the retained buffer")
      layout:destroy()
    end
  end
end

local function without_nested_events(work)
  api.nvim_create_autocmd("User", { pattern = "SilentClose", once = true, callback = work })
  api.nvim_exec_autocmds("User", { pattern = "SilentClose" })
end

function cases.window_missed_close()
  devon.setup()
  for _, mode in ipairs(modes) do
    for _, route in ipairs({ "reopen", "idle", "normal" }) do
      local before = api.nvim_get_autocmds({})
      local closed = 0
      local window = devon.win.new(mode, {
        position = "right",
        width = 20,
        on_close = function()
          closed = closed + 1
        end,
      })
      local first = assert(window:open())
      local function close()
        api.nvim_win_close(first, true)
      end
      if route == "normal" then
        close()
      else
        without_nested_events(close)
      end
      if route == "idle" then
        api.nvim_exec_autocmds("SafeState", {})
        scheduled_checkpoint()
        expect(1, closed, "retire silent close without reopening")
      end
      local second = assert(window:open())
      scheduled_checkpoint()
      expect(1, closed, mode .. " old generation notified once")
      assert(first ~= second and window:winid() == second)
      window:destroy()
      scheduled_checkpoint()
      expect(2, closed, "new window closed once")
      expect(before, api.nvim_get_autocmds({}), "no stale window observers")
    end
  end
end

function cases.layout_releases_moved_window()
  for _, route in ipairs({ "settled", "close", "destroy", "pending" }) do
    local host = new_grid(160, 40)
    vim.cmd.tabnew()
    local target = api.nvim_get_current_win()
    vim.cmd.tabprevious()
    local layout, closes = console("split", {
      panes = { { name = "primary", role = "code", bufnr = 0 }, { name = "detail" } },
    })
    local id, detail = open_pair(layout)
    local user = code_buffer({ "first", "second" })
    api.nvim_set_current_win(host)
    if route == "pending" then
      api.nvim_win_close(detail, true)
    end
    api.nvim_win_set_config(id, { split = "right", win = target })
    api.nvim_win_set_buf(id, user)
    api.nvim_win_set_cursor(id, { 2, 1 })
    local focus = api.nvim_get_current_win()
    if route == "close" then
      layout:close()
    elseif route == "destroy" then
      layout:destroy()
    elseif route == "settled" then
      api.nvim_exec_autocmds("SafeState", {})
    end
    scheduled_checkpoint()
    layout:destroy()
    expect(1, closes(), route .. " retire old layout once")
    expect(true, api.nvim_win_is_valid(id), route .. " leave the moved window open")
    expect(user, api.nvim_win_get_buf(id), "leave the new tab's buffer intact")
    expect({ 2, 1 }, api.nvim_win_get_cursor(id), "preserve view")
    expect(focus, api.nvim_get_current_win(), "preserve focus")
    vim.cmd.tabonly()
  end
end

function cases.layout_missed_close()
  for _, mode in ipairs(modes) do
    for _, route in ipairs({ "resize", "tab", "idle", "reopen" }) do
      new_grid(120, 40)
      local host = api.nvim_get_current_win()
      local layout, closes = console(mode)
      local before = api.nvim_get_autocmds({ event = "OptionSet" })
      if route == "tab" then
        vim.cmd.tabnew()
      end
      local primary, detail = open_pair(layout)
      without_nested_events(function()
        if route == "tab" then
          vim.cmd("tabclose!")
        else
          api.nvim_set_current_win(host)
          api.nvim_win_close(detail, true)
        end
      end)
      if route == "reopen" then
        open_pair(layout)
      elseif route == "idle" then
        api.nvim_exec_autocmds("SafeState", {})
      else
        api.nvim_exec_autocmds("VimResized", {})
      end
      scheduled_checkpoint()
      scheduled_checkpoint()
      expect(1, closes(), mode .. " missed " .. route)
      assert(not api.nvim_win_is_valid(primary) and not api.nvim_win_is_valid(detail))
      if route == "reopen" then
        assert(layout:is_open() and layout:winid("detail") ~= detail)
      else
        expect_closed_layout(layout)
        expect(host, api.nvim_get_current_win(), "preserve foreground")
        expect(before, api.nvim_get_autocmds({ event = "OptionSet" }), "release layout observers")
        open_pair(layout)
      end
      layout:destroy()
      expect(2, closes(), "new generation closes independently")
    end
  end
end

function cases.layout_external_close_reopen_race()
  for _, mode in ipairs(modes) do
    new_grid(120, 40)
    local layout, closes = console(mode)
    local primary, retiring = open_pair(layout)
    local detail_buf = layout:pane("detail"):bufnr()
    external_close(layout, primary, retiring, false)
    local fresh_primary, fresh_detail = open_pair(layout)
    assert(
      retiring ~= fresh_detail,
      "reopen allocates a fresh detail window before draining cleanup"
    )
    scheduled_checkpoint()
    expect(false, api.nvim_win_is_valid(retiring), "cleanup closes the old sibling after reopen")
    expect(true, api.nvim_win_is_valid(fresh_primary), "cleanup preserves the new primary")
    expect(true, api.nvim_win_is_valid(fresh_detail), "cleanup preserves the new detail")
    expect(true, layout:is_open(), "cleanup leaves the reopened layout open")
    expect(
      { fresh_primary, fresh_detail },
      { layout:winid("primary"), layout:winid("detail") },
      "cleanup preserves the new public bindings"
    )
    expect(
      detail_buf,
      api.nvim_win_get_buf(fresh_detail),
      "the fresh window still displays the retained buffer"
    )
    expect(1, closes(), "reopen race emits one on_close")
    layout:destroy()
  end
end

function cases.layout_external_close_destroy_race()
  for _, mode in ipairs(modes) do
    local host = new_grid(120, 40)
    local layout, closes = console(mode)
    local primary, retiring = open_pair(layout)
    local primary_buf, detail_buf = layout:pane("primary"):bufnr(), layout:pane("detail"):bufnr()
    external_close(layout, primary, retiring, false)
    layout:destroy()
    scheduled_checkpoint()
    expect(false, api.nvim_win_is_valid(retiring), "destroy race retires the sibling")
    expect({ host }, api.nvim_list_wins(), "destroy race preserves the host and leaks no windows")
    expect(false, api.nvim_buf_is_valid(primary_buf), "destroy race deletes the primary buffer")
    expect(false, api.nvim_buf_is_valid(detail_buf), "destroy race deletes the sibling buffer")
    expect(1, closes(), "the destroy race emits on_close once")
  end
end

function cases.layout_only_hands_back_the_sole_split()
  for _, tab_count in ipairs({ 1, 2 }) do
    new_grid(120, 40)
    local other_tab
    if tab_count == 2 then
      other_tab = api.nvim_get_current_tabpage()
      vim.cmd.tabnew()
    end
    local tab = api.nvim_get_current_tabpage()
    local host = api.nvim_get_current_buf()
    local layout, closes = console("split", {
      panes = { { name = "primary" }, { name = "detail", bufnr = host, role = "code" } },
    })
    local primary, detail = open_pair(layout)
    local primary_buf = layout:pane("primary"):bufnr()
    expect(true, vim.wo[primary].winfixbuf, "owned pane starts pinned")
    api.nvim_set_current_win(primary)
    vim.cmd.only()
    expect_closed_layout(layout)
    scheduled_checkpoint()
    expect(false, api.nvim_win_is_valid(detail), ":only closes the other pane")
    expect(true, api.nvim_tabpage_is_valid(tab), ":only preserves the affected tabpage")
    expect(tab, api.nvim_get_current_tabpage(), ":only keeps the affected tabpage current")
    expect(tab_count, #api.nvim_list_tabpages(), ":only preserves the tab count")
    expect(
      { primary },
      api.nvim_tabpage_list_wins(tab),
      ":only hands back the sole window in place"
    )
    expect(
      host,
      api.nvim_win_get_buf(primary),
      ":only restores the host borrowed by the other pane"
    )
    expect(false, vim.wo[primary].winfixbuf, ":only releases the pane pin")
    expect(1, closes(), ":only emits on_close once")
    expect(true, api.nvim_buf_is_valid(primary_buf), ":only retains the closed layout buffer")
    layout:destroy()
    expect(
      { primary },
      api.nvim_tabpage_list_wins(tab),
      "destroy leaves the handed-back window intact"
    )
    if other_tab then
      expect(true, api.nvim_tabpage_is_valid(other_tab), "the other tabpage survives hand-back")
      vim.cmd.tabonly()
    end
  end
end

function cases.layout_only_during_widget_hooks_hands_back_the_host()
  for _, hook in ipairs({ "attach", "on_resize" }) do
    for _, tab_count in ipairs({ 1, 2 }) do
      new_grid(120, 40)
      if tab_count == 2 then
        vim.cmd.tabnew()
      end
      local tab, host = api.nvim_get_current_tabpage(), api.nvim_get_current_buf()
      local survivor
      local widget = {
        attach = function() end,
        detach = function() end,
        destroy = function() end,
      }
      widget[hook] = function(_, ctx)
        survivor = ctx.winid
        api.nvim_set_current_win(survivor)
        vim.cmd.only()
      end
      local layout, closes = console("split", {
        orientation = "horizontal",
        panes = {
          { name = "primary", widget = widget, win_opts = { winfixwidth = true, number = true } },
          { name = "detail", bufnr = host, role = "code" },
        },
      })
      local owned = layout:pane("primary"):bufnr()
      if hook == "attach" then
        expect(false, layout:open(), "attach-time :only cancels opening")
      else
        open_pair(layout)
        api.nvim_exec_autocmds("VimResized", { modeline = false })
        scheduled_checkpoint()
      end
      assert(survivor, "widget hook executes :only in its pane")
      expect_closed_layout(layout)
      expect({ survivor }, api.nvim_tabpage_list_wins(tab), ":only returns the existing split")
      expect(tab, api.nvim_get_current_tabpage(), ":only keeps the affected tab current")
      expect(tab_count, #api.nvim_list_tabpages(), ":only keeps the tab count")
      expect(host, api.nvim_win_get_buf(survivor), ":only restores the original host buffer")
      expect(false, vim.wo[survivor].winfixbuf, ":only releases the Devon pin")
      expect(false, vim.wo[survivor].winfixwidth, ":only restores the prior width option")
      expect(false, vim.wo[survivor].number, ":only restores the prior number option")
      expect(true, api.nvim_buf_is_valid(owned), "rollback retains the owned pane buffer")
      expect(hook == "attach" and 0 or 1, closes(), "only an open layout emits on_close")
      layout:destroy()
      expect(true, api.nvim_win_is_valid(survivor), "destroy keeps the handed-back window")
      if tab_count == 2 then
        vim.cmd.tabonly()
      end
    end
  end
end

function cases.layout_only_keeps_the_shared_host_in_its_lent_pane()
  new_grid(120, 40)
  local host_buf = code_buffer({ "host text" })
  api.nvim_set_current_buf(host_buf)
  local layout, closes = console("split", {
    panes = {
      {
        name = "primary",
        bufnr = host_buf,
        attachment = "lent_display",
        title = "Lent host",
        win_opts = { number = true },
      },
      { name = "detail", bufnr = host_buf, role = "code" },
    },
  })
  local primary, detail = open_pair(layout)
  expect(host_buf, api.nvim_win_get_buf(primary), "the lent pane displays the original host")
  expect(host_buf, api.nvim_win_get_buf(detail), "the code pane shares the host")
  expect(true, vim.wo[primary].winfixbuf, "Devon pins the lent pane")
  expect(true, vim.wo[primary].number, "Devon applies the pane option")
  contains(vim.wo[primary].winbar, "Lent host", "Devon adds the pane title")

  api.nvim_set_current_win(primary)
  local added = 0
  local watch = api.nvim_create_autocmd("BufAdd", {
    callback = function()
      added = added + 1
    end,
  })
  vim.cmd.only()
  scheduled_checkpoint()
  api.nvim_del_autocmd(watch)
  expect_closed_layout(layout)
  expect({ primary }, api.nvim_list_wins(), ":only keeps the surviving split")
  expect(host_buf, api.nvim_win_get_buf(primary), "retirement keeps the original host in place")
  expect({ "host text" }, lines(host_buf), "retirement preserves the host contents")
  expect(0, added, "retirement creates no fallback buffer")
  expect(false, vim.wo[primary].winfixbuf, "retirement releases the Devon pin")
  expect(false, vim.wo[primary].number, "retirement restores the window option")
  expect("", vim.wo[primary].winbar, "retirement releases the Devon winbar")
  expect("", vim.wo[primary].winhighlight, "retirement releases the Devon focus chrome")
  expect(1, closes(), ":only emits on_close once")
  layout:destroy()
end

function cases.layout_only_discards_an_unused_hand_back_buffer()
  new_grid(120, 40)
  local host, caller = code_buffer(), code_buffer()
  api.nvim_set_current_buf(host)
  vim.bo[host].bufhidden = "wipe"
  local layout = console("split")
  local primary = open_pair(layout)
  vim.cmd.only()
  expect(false, api.nvim_buf_is_valid(host), "the original host is gone")
  local blank
  api.nvim_create_autocmd("BufAdd", {
    once = true,
    callback = function(ev)
      blank = ev.buf
      api.nvim_win_set_buf(primary, caller)
    end,
  })
  scheduled_checkpoint()
  expect(caller, api.nvim_win_get_buf(primary), "hand-back keeps the caller's BufAdd selection")
  expect(false, api.nvim_buf_is_valid(assert(blank)), "the unused fallback buffer is deleted")
  layout:destroy()
end

function cases.layout_only_preserves_a_replaced_pin_on_the_same_lent_buffer()
  for _, phase in ipairs({ "after_close", "attach", "on_resize", "on_close" }) do
    new_grid(120, 40)
    local lent = code_buffer({ "lent display" })
    local survivor
    local function replace_options()
      for _, option in ipairs({ "winfixbuf", "winfixwidth", "winfixheight" }) do
        vim.wo[survivor][option] = false
        vim.wo[survivor][option] = true
      end
    end
    local widget = { attach = function() end, detach = function() end, destroy = function() end }
    if phase == "attach" or phase == "on_resize" then
      widget[phase] = function(_, ctx)
        survivor = ctx.winid
        api.nvim_set_current_win(survivor)
        vim.cmd.only()
        replace_options()
      end
    end
    local before = api.nvim_get_autocmds({ event = "OptionSet" })
    local layout = console("split", {
      panes = {
        {
          name = "primary",
          bufnr = lent,
          attachment = "lent_display",
          widget = widget,
          win_opts = { winfixwidth = true, winfixheight = true, number = true },
        },
        { name = "detail" },
      },
      on_close = phase == "on_close" and replace_options or nil,
    })
    if phase == "attach" then
      expect(false, layout:open(), ":only in attach cancels opening")
    else
      local primary = open_pair(layout)
      expect(true, vim.wo[primary].winfixbuf, "the lent display starts with a Devon pin")
      if phase == "on_resize" then
        api.nvim_exec_autocmds("VimResized", { modeline = false })
      else
        survivor = primary
        vim.cmd.only()
        if phase == "after_close" then
          replace_options()
        end
      end
    end
    scheduled_checkpoint()
    expect_closed_layout(layout)
    expect({ survivor }, api.nvim_list_wins(), ":only keeps the surviving window")
    expect(lent, api.nvim_win_get_buf(survivor), "re-pinning keeps the same lent buffer")
    expect(true, vim.wo[survivor].winfixbuf, phase .. " preserves the caller's pin")
    expect(true, vim.wo[survivor].winfixwidth, phase .. " preserves the caller's width option")
    expect(true, vim.wo[survivor].winfixheight, phase .. " preserves the caller's height option")
    expect(false, vim.wo[survivor].number, phase .. " restores Devon's number option")
    expect(before, api.nvim_get_autocmds({ event = "OptionSet" }), "retirement removes observers")
    layout:destroy()
  end
end

function cases.native_buffer_switch_restores_the_outgoing_lent_window_options()
  for _, retire in ipairs({ false, true }) do
    local host = new_grid(120, 40)
    local lent, caller = code_buffer(), code_buffer()
    local opts = {
      bufnr = lent,
      attachment = "lent_display",
      title = "Lent",
      win_opts = { number = true, wrap = false, winfixbuf = false },
    }
    local root, id
    if retire then
      root = console("split", {
        panes = { vim.tbl_extend("force", opts, { name = "primary" }), { name = "detail" } },
      })
      id = open_pair(root)
    else
      root = devon.win.new("split", opts)
      id = assert(root:open())
    end
    local function options()
      return { vim.wo[id].number, vim.wo[id].wrap }
    end
    expect({ true, false }, options(), "the display applies Devon options")
    api.nvim_set_current_win(host)
    expect({ true, false }, options(), "a focus change leaves the display options active")
    api.nvim_set_current_win(id)
    if retire then
      vim.cmd.only()
    end
    vim.cmd.buffer(caller)
    if retire then
      scheduled_checkpoint()
    end
    expect({ false, true }, options(), "the caller buffer keeps its local options")
    vim.cmd.buffer(lent)
    expect({ false, true }, options(), "revisiting the lent buffer keeps its original options")
    expect("", vim.wo[id].winbar, "revisiting the lent buffer does not restore Devon's winbar")
    root:destroy()
  end
end

function cases.layout_only_releases_recorded_options_after_a_buffer_switch()
  for _, devon_sets_width in ipairs({ true, false }) do
    new_grid(120, 40)
    local opts = { number = true }
    if devon_sets_width then
      opts.winfixwidth = true
    end
    local layout = console("split", {
      panes = { { name = "primary", win_opts = opts }, { name = "detail" } },
    })
    local primary = open_pair(layout)
    expect(devon_sets_width, vim.wo[primary].winfixwidth, "Devon only writes requested width")
    if not devon_sets_width then
      vim.wo[primary].winfixwidth = true
    end
    vim.wo[primary].winfixheight = true
    vim.cmd.only()
    expect_closed_layout(layout)
    vim.wo[primary].winfixbuf = false
    local caller = code_buffer({ "selected before deferred cleanup" })
    vim.cmd.buffer(caller)
    vim.wo[primary].winfixbuf = true
    scheduled_checkpoint()
    expect(caller, api.nvim_win_get_buf(primary), "retirement keeps the caller's new buffer")
    expect(true, vim.wo[primary].winfixbuf, "retirement keeps the caller's pin")
    expect(
      not devon_sets_width,
      vim.wo[primary].winfixwidth,
      "retirement restores only Devon width"
    )
    expect(true, vim.wo[primary].winfixheight, "retirement keeps the caller's height option")
    expect(false, vim.wo[primary].number, "retirement releases the recorded number option")
    layout:destroy()
  end
end

function cases.layout_only_preserves_caller_pins_and_buffers()
  for _, pane_spec in ipairs({
    { name = "primary", role = "code", attachment = "borrowed_readonly" },
    { name = "primary", win_opts = "inherit", attachment = "lent_display" },
  }) do
    new_grid(120, 40)
    local caller = code_buffer()
    pane_spec.bufnr = caller
    local layout, closes = console("split", { panes = { pane_spec, { name = "detail" } } })
    local primary = open_pair(layout)
    vim.wo[primary].winfixbuf = true
    vim.cmd.only()
    expect_closed_layout(layout)
    scheduled_checkpoint()
    expect({ primary }, api.nvim_list_wins(), ":only keeps the caller's window")
    expect(caller, api.nvim_win_get_buf(primary), ":only keeps the caller's buffer")
    expect(true, vim.wo[primary].winfixbuf, ":only preserves the caller's winfixbuf")
    expect({}, mapping(caller, "q"), ":only detaches layout actions from the caller buffer")
    expect(1, closes(), ":only emits on_close once")
    layout:destroy()
    expect(caller, api.nvim_win_get_buf(primary), "destroy preserves caller window and buffer")
  end

  new_grid(120, 40)
  local layout, closes = console("split")
  local primary = open_pair(layout)
  local caller = code_buffer({ "selected after :only" })
  vim.cmd.only()
  expect_closed_layout(layout)
  vim.wo[primary].winfixbuf = false
  api.nvim_win_set_buf(primary, caller)
  vim.wo[primary].winfixbuf = true
  scheduled_checkpoint()
  expect({ primary }, api.nvim_list_wins(), "deferred hand-back keeps the surviving window")
  expect(caller, api.nvim_win_get_buf(primary), "deferred hand-back keeps the user's new buffer")
  expect(true, vim.wo[primary].winfixbuf, "deferred hand-back preserves the new user pin")
  expect(1, closes(), ":only emits on_close once after a buffer change")
  layout:destroy()
end

function cases.layout_tabclose()
  for _, mode in ipairs(modes) do
    local host = new_grid(120, 40)
    local host_tab = api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    local tab = api.nvim_get_current_tabpage()
    local layout, closes = console(mode)
    local primary, detail = open_pair(layout)
    local bufnr = layout:pane("detail"):bufnr()
    vim.cmd.tabclose()
    scheduled_checkpoint()
    expect_closed_layout(layout)
    expect(false, api.nvim_tabpage_is_valid(tab), ":tabclose closes the layout's tabpage")
    expect(false, api.nvim_win_is_valid(primary), ":tabclose closes the primary window")
    expect(false, api.nvim_win_is_valid(detail), ":tabclose closes the detail window")
    expect(host_tab, api.nvim_get_current_tabpage(), ":tabclose preserves the host tabpage")
    expect({ host }, api.nvim_list_wins(), ":tabclose creates no replacement windows")
    expect(1, closes(), ":tabclose emits on_close once")
    expect(true, api.nvim_buf_is_valid(bufnr), ":tabclose is reversible")
    layout:destroy()
  end
end

local function vim_resized(cols, usable_rows)
  vim.o.columns, vim.o.lines = cols, usable_rows + vim.o.cmdheight
  api.nvim_exec_autocmds("VimResized", { modeline = false })
  scheduled_checkpoint()
end

local function win_resized(windows)
  -- :doautocmd leaves the native read-only v:event empty. Supply its transient payload.
  local previous = rawget(vim.v, "event")
  rawset(vim.v, "event", { windows = windows })
  local ok, err = pcall(api.nvim_exec_autocmds, "WinResized", { modeline = false })
  rawset(vim.v, "event", previous)
  assert(ok, err)
  scheduled_checkpoint()
end

function cases.split_shared_boundary()
  local anchors = { left = "left", right = "right", above = "top", below = "bottom" }
  for _, pos in ipairs({ "right", "below", "left", "above" }) do
    local horizontal = pos == "left" or pos == "right"
    local axis = horizontal and "width" or "height"
    local fixed = horizontal and "winfixwidth" or "winfixheight"
    local size = horizontal and api.nvim_win_get_width or api.nvim_win_get_height
    local cross = horizontal and api.nvim_win_get_height or api.nvim_win_get_width
    local host = new_grid(120, 40)
    local initial, remaining, extra =
      horizontal and 22 or 7, horizontal and 72 or 20, horizontal and 24 or 10
    local other = api.nvim_open_win(0, false, { split = pos, win = host, [axis] = extra })
    local split = devon.split({ win = host, position = pos, [axis] = initial, enter = false })
    local id = assert(split:open())
    local old_cross = { cross(id), cross(host), cross(other) }
    local function check(expected)
      expect(
        { expected, remaining + initial - expected, extra },
        { size(id), size(host), size(other) },
        pos .. " pair"
      )
      expect(old_cross, { cross(id), cross(host), cross(other) }, pos .. " other axis")
      expect(host, api.nvim_get_current_win(), pos .. " preserves focus")
    end
    check(initial)
    local function adjust()
      split:update({ [axis] = initial + 3 })
      check(initial + 3)
      split:update({ [axis] = initial })
      check(initial)
    end
    if api.nvim_win_resize then
      local calls = 0
      with_replacement(api, "nvim_win_resize", function(resize)
        return function(win, w, h, opts)
          calls = calls + 1
          expect(
            { id, -1, anchors[pos] },
            { win, horizontal and h or w, opts.anchor },
            "single axis and fixed edge"
          )
          return resize(win, w, h, opts)
        end
      end, adjust)
      expect(2, calls, "both updates use the supported resize API")
    else
      adjust()
    end
    vim.wo[host][fixed] = true
    split:update({ [axis] = initial + 5 })
    check(initial)
    vim.wo[host][fixed] = false
    split:update({ [axis] = 500 })
    assert(size(host) >= 1 and size(id) > initial, "clamp to adjacent room")
    check(size(id))
    split:update({ [axis] = initial })
    check(initial)
    local nested =
      api.nvim_open_win(0, false, { win = host, split = horizontal and "below" or "right" })
    old_cross = { cross(id), cross(host), cross(other) }
    adjust()
    expect(remaining, size(nested), "the shared host frame stays aligned")
    vim.wo[nested][fixed] = true
    split:update({ [axis] = initial + 3 })
    check(initial)
    vim.wo[nested][fixed] = false
    api.nvim_win_close(nested, true)
    local opposite = ({ left = "right", right = "left", above = "below", below = "above" })[pos]
    api.nvim_win_set_config(id, { split = opposite, win = host, [axis] = initial })
    api.nvim_win_set_config(other, { split = opposite, win = id, [axis] = extra })
    initial, remaining, extra = size(id), size(host), size(other)
    old_cross = { cross(id), cross(host), cross(other) }
    check(initial)
    adjust()
    split:destroy()
    api.nvim_win_close(other, true)
  end
end

function cases.layout_diff_refresh()
  local host = new_grid(120, 40)
  vim.cmd("diffthis")
  vim.cmd("vnew")
  local target, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  vim.cmd("diffthis")
  local function resources()
    local bufs = {}
    for _, b in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_is_valid(b) then
        table.insert(bufs, b)
      end
    end
    local hooks = {}
    for _, ev in ipairs(api.nvim_get_autocmds({})) do
      if (ev.group_name or ""):match("^Devon") and ev.group_name ~= "DevonTheme" then
        table.insert(hooks, ev.id)
      end
    end
    return {
      api.nvim_get_current_win(),
      fn.winlayout(),
      bufs,
      devon.buf.record(buf),
      hooks,
      mapping(buf, "q"),
    }
  end
  for _, kind in ipairs({ "split", "layout" }) do
    for _, stale in ipairs({ true, false }) do
      local before = resources()
      local handle = kind == "split" and devon.split({ win = target, role = "code", bufnr = buf })
        or devon.layout.new({
          mode = "split",
          panes = { { name = "left" }, { name = "right", role = "code", bufnr = buf } },
        })
      local created = resources()
      local attempts, delivered, called = 0, false, false
      local token = devon.guard.token()
      local tab = api.nvim_get_current_tabpage()
      api.nvim_create_autocmd("DiffUpdated", {
        once = true,
        callback = function()
          called = true
          if fn.has("nvim-0.13") == 1 then
            local ok, err = pcall(handle.open, handle)
            assert(
              (not ok and tostring(err):find("E242", 1, true)) or (ok and not err),
              tostring(err)
            )
            expect(created, resources(), kind .. " forbidden open rolls back")
          end
          vim.schedule(function()
            delivered = true
            if
              not token:is_cancelled()
              and api.nvim_get_current_tabpage() == tab
              and api.nvim_win_is_valid(target)
              and api.nvim_win_get_buf(target) == buf
            then
              attempts = attempts + 1
              assert(handle:open())
            end
          end)
        end,
      })
      api.nvim_buf_set_lines(buf, 0, -1, false, { kind .. tostring(stale) })
      vim.cmd("diffupdate")
      assert(called, "native DiffUpdated required")
      if stale then
        token:cancel()
      end
      scheduled_checkpoint()
      assert(delivered)
      expect(stale and 0 or 1, attempts, "scheduled open count")
      expect(not stale, handle:is_open(), "only a current request opens")
      handle:destroy()
      scheduled_checkpoint()
      expect(before, resources(), kind .. " disposal releases constructor state")
      assert(api.nvim_win_is_valid(host))
    end
  end
end

function cases.layout_global_resize_and_expected_closes()
  local host = new_grid(120, 40)
  local host_buf = api.nvim_win_get_buf(host)
  local widget, calls = detail_widget()
  local rebinds = {}
  local layout, closes = console("float", {
    panes = { { name = "primary" }, { name = "detail", widget = widget } },
    on_pane_rebind = function(...)
      expect(2, select("#", ...), "on_pane_rebind passes exactly two arguments")
      local name, winid = ...
      expect("string", type(name), "on_pane_rebind passes the pane name")
      assert(winid == nil or (type(winid) == "number" and winid % 1 == 0), "rebind window ID type")
      rebinds[#rebinds + 1] = { name, winid }
    end,
  })
  local primary, detail = open_pair(layout)
  expect({ { "primary", primary }, { "detail", detail } }, rebinds, "opening rebinds both panes")
  expect("horizontal", layout:orientation(), "wide console opens horizontally")
  local changes = 0
  local unsubscribe = layout:on("orientation", function()
    changes = changes + 1
  end)
  api.nvim_set_current_win(host)
  scheduled_checkpoint()

  local resize_before = calls.resize
  local width_before = api.nvim_win_get_width(detail)
  vim_resized(136, 42)
  expect(host_buf, api.nvim_get_current_buf(), "VimResized runs from the host buffer")
  expect(
    { primary, detail },
    { layout:winid("primary"), layout:winid("detail") },
    "same-binding resize preserves both windows"
  )
  assert(
    width_before ~= api.nvim_win_get_width(detail),
    "global VimResized applies new pane geometry"
  )
  expect(resize_before + 1, calls.resize, "same-binding resize calls widget on_resize once")
  expect(1, calls.attach, "same-binding resize does not reattach")
  expect(0, calls.detach, "same-binding resize does not detach")
  expect(0, calls.dispose, "same-binding resize retains the writer grant")

  -- Only the explicit window list below should deliver this simulated change.
  vim.cmd("noautocmd set columns=70 lines=55")
  win_resized({ host })
  expect("horizontal", layout:orientation(), "WinResized ignores unrelated windows")
  expect(0, changes, "unrelated changes emit no orientation event")
  win_resized({ host, detail })
  expect(
    host_buf,
    api.nvim_get_current_buf(),
    "member WinResized is delivered from the host buffer"
  )
  expect("vertical", layout:orientation(), "WinResized scans past unrelated IDs in v:event.windows")
  expect(1, changes, "topology change emits one orientation event")
  expect(true, layout:is_open(), "expected WinClosed preserves open state")
  expect(0, closes(), "expected WinClosed does not emit on_close")

  local former_detail = assert(layout:winid("detail"))
  assert(layout:focus("primary"))
  api.nvim_set_current_win(host)
  vim_resized(40, 11)
  expect("single", layout:orientation(), "global VimResized collapses from the host buffer")
  expect(nil, layout:winid("detail"), "single orientation unbinds the detail pane")
  expect(
    false,
    api.nvim_win_is_valid(former_detail),
    "relayout physically retires the detail window"
  )
  expect(true, layout:is_open(), "relayout closure is still open")
  expect(0, closes(), "expected relayout closure leaves on_close untouched")
  expect(2, changes, "each actual orientation change emits once")
  expect(
    { { "primary", primary }, { "detail", detail }, { "detail", nil } },
    rebinds,
    "collapse rebinds the hidden detail pane with an explicit nil winid"
  )
  unsubscribe()
  layout:destroy()
  expect(1, calls.destroy, "layout destroy calls the original widget once")
end

function cases.layout_background_float_resize_stays_in_its_tab()
  new_grid(40, 12)
  local tab = api.nvim_get_current_tabpage()
  local layout, closes = console("float")
  expect(true, layout:open(), "narrow float layout opens")
  expect("single", layout:orientation(), "narrow layout starts with only its primary pane")
  local primary = assert(layout:winid("primary"))
  expect(nil, layout:winid("detail"), "detail starts hidden")

  vim.cmd.tabnew()
  local user_tab, user_win = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
  vim_resized(120, 39)
  expect("horizontal", layout:orientation(), "background resize reveals the second pane")
  expect(primary, layout:winid("primary"), "resize preserves the original pane window")
  local detail = assert(layout:winid("detail"))
  expect(tab, api.nvim_win_get_tabpage(primary), "primary stays in the original tab")
  expect(tab, api.nvim_win_get_tabpage(detail), "detail opens in the original tab")
  expect({ user_win }, api.nvim_tabpage_list_wins(user_tab), "user tab gains no windows")
  expect(user_tab, api.nvim_get_current_tabpage(), "resize preserves the user's current tab")
  expect(user_win, api.nvim_get_current_win(), "resize preserves the user's current window")

  vim.cmd("tabclose " .. api.nvim_tabpage_get_number(tab))
  scheduled_checkpoint()
  expect_closed_layout(layout)
  expect(1, closes(), "closing the background tab closes the layout once")
  expect({ user_win }, api.nvim_list_wins(), "closing the background tab preserves the user window")
  local reopened_primary, reopened_detail = open_pair(layout)
  expect(user_tab, api.nvim_win_get_tabpage(reopened_primary), "reopen tracks its new tab")
  expect(
    user_tab,
    api.nvim_win_get_tabpage(reopened_detail),
    "both reopened floats use the new tab"
  )
  layout:destroy()
end

function cases.layout_failed_split_relayout_closes_atomically()
  local host = new_grid(120, 40)
  local layout, closes = console("split")
  local primary, detail = open_pair(layout)
  expect("horizontal", layout:orientation(), "wide split layout starts horizontal")
  local detail_bufnr = layout:pane("detail"):bufnr()
  api.nvim_set_current_win(host)
  local attempted_detail
  api.nvim_create_autocmd("BufWinEnter", {
    buffer = detail_bufnr,
    once = true,
    callback = function()
      local windows = fn.win_findbuf(detail_bufnr)
      expect(1, #windows, "relayout opens one replacement detail window")
      attempted_detail = windows[1]
      api.nvim_win_close(attempted_detail, true)
    end,
  })
  local changes = 0
  layout:on("orientation", function()
    changes = changes + 1
  end)
  vim_resized(70, 54)
  assert(attempted_detail and attempted_detail ~= detail, "BufWinEnter ran on the new detail pane")
  expect_closed_layout(layout)
  for _, id in ipairs({ primary, detail, attempted_detail }) do
    expect(false, api.nvim_win_is_valid(id), "rollback leaves no previous or replacement pane")
  end
  expect({ host }, api.nvim_list_wins(), "rollback preserves the host window")
  expect({}, mapping(detail_bufnr, "q"), "rollback clears the former pane's close mapping")
  expect(0, changes, "failed relayout emits no orientation change")
  expect(1, closes(), "failed relayout closes once")
  open_pair(layout)
  expect("vertical", layout:orientation(), "closed layout can reopen in the new orientation")
  expect(detail_bufnr, layout:pane("detail"):bufnr(), "rollback retains the detail buffer")

  api.nvim_set_current_win(host)
  api.nvim_create_autocmd("BufWinEnter", {
    buffer = detail_bufnr,
    once = true,
    callback = function()
      layout:close()
    end,
  })
  vim_resized(120, 39)
  expect_closed_layout(layout)
  expect({ host }, api.nvim_list_wins(), "closing during relayout also retires the in-flight split")
  expect(2, closes(), "closing during relayout emits one additional on_close")
  open_pair(layout)
  expect("horizontal", layout:orientation(), "a cancelled relayout is also reversible")
  layout:destroy()
end

function cases.layout_shared_buffer_views()
  for _, mode in ipairs(modes) do
    new_grid(120, 40)
    vim.o.scrolloff = 0
    local shared = code_buffer(row_text(80))
    local layout = console(mode, {
      panes = {
        { name = "primary", role = "code", bufnr = shared, attachment = "borrowed_readonly" },
        { name = "detail", role = "code", bufnr = shared, attachment = "borrowed_readonly" },
      },
    })
    local primary, detail = open_pair(layout)
    local function view(winid)
      return api.nvim_win_call(winid, function()
        local saved = fn.winsaveview()
        return { lnum = saved.lnum, col = saved.col, topline = saved.topline }
      end)
    end
    local primary_view = { lnum = 24, col = 3, topline = 19 }
    local detail_view = { lnum = 57, col = 5, topline = 51 }
    api.nvim_win_call(primary, function()
      fn.winrestview(primary_view)
    end)
    api.nvim_win_call(detail, function()
      fn.winrestview(detail_view)
    end)
    expect(primary_view, view(primary), "primary keeps its own cursor and scrolling")
    expect(detail_view, view(detail), "detail has a different view on the same buffer")
    expect(shared, api.nvim_win_get_buf(primary), "primary displays the borrowed buffer")
    expect(shared, api.nvim_win_get_buf(detail), "detail displays the same borrowed buffer")
    layout:close()
    primary, detail = open_pair(layout)
    expect(primary_view, view(primary), "reopen restores the primary view")
    expect(detail_view, view(detail), "reopen restores the independent detail view")
    layout:destroy()
    expect(row_text(80), lines(shared), "teardown preserves the shared caller buffer")
  end
end

local function expect_orientation_steps(layout, steps)
  for _, step in ipairs(steps) do
    local cols, rows, expected = unpack(step)
    vim_resized(cols, rows)
    expect(expected, layout:orientation(), ("orientation at %dx%d usable cells"):format(cols, rows))
    expect(true, layout:is_open(), "orientation change keeps the layout open")
  end
end

function cases.layout_partial_breakpoints_and_explicit_sizes()
  -- One configured border contributes two cells on each axis across the two panes.
  new_grid(92, 41)
  local layout = console("float", {
    border = "none",
    panes = {
      { name = "primary", size = 40, border = "single" },
      { name = "detail", size = { cells = 50 } },
    },
  })
  open_pair(layout)
  expect(
    "horizontal",
    layout:orientation(),
    "number plus cells and border overhead fit at 92 columns"
  )
  expect_orientation_steps(layout, {
    { 91, 40, "single" },
    { 95, 40, "single" },
    { 96, 40, "horizontal" },
  })
  layout:destroy()

  new_grid(110, 31)
  layout = console("float", {
    border = "none",
    hysteresis = 4,
    breakpoints = { horizontal = { cols = 110 } },
    panes = {
      { name = "primary", size = { min = 12 }, border = "single" },
      { name = "detail", size = { cells = 14 } },
    },
  })
  open_pair(layout)
  expect("horizontal", layout:orientation(), "partial override applies its horizontal width")
  expect_orientation_steps(layout, {
    { 109, 28, "vertical" },
    { 113, 28, "vertical" },
    { 114, 28, "horizontal" },
    { 109, 27, "single" },
    { 109, 31, "single" },
    { 109, 32, "vertical" },
  })
  layout:destroy()
end

function cases.layout_full_breakpoints_and_hysteresis()
  new_grid(88, 28)
  local layout = console("float", {
    border = "none",
    hysteresis = 4,
    breakpoints = { horizontal = { cols = 88, lines = 27 }, vertical = { cols = 70, lines = 16 } },
  })
  open_pair(layout)
  expect(
    "horizontal",
    layout:orientation(),
    "full override can enter horizontal below the built-in width"
  )
  expect_orientation_steps(layout, {
    { 88, 26, "vertical" },
    { 69, 26, "single" },
    { 74, 19, "single" },
    { 73, 20, "single" },
    { 74, 20, "vertical" },
    { 70, 16, "vertical" },
    { 70, 15, "single" },
    { 80, 24, "vertical" },
    { 91, 31, "vertical" },
    { 92, 30, "vertical" },
    { 92, 31, "horizontal" },
  })
  layout:destroy()
end

function cases.layout_aggregate_defaults_for_unspecified_minimums()
  local sizes = {
    { label = "{}", value = {} },
    { label = "max", value = { max = 80 } },
    { label = "ratio", value = { ratio = 0.4 } },
    { label = "ratio and max", value = { ratio = 0.4, max = 80 } },
    { label = "auto", value = "auto" },
    { label = "nil" },
  }
  for index, size in ipairs(sizes) do
    new_grid(96, 21)
    local first, second = 8, size.value
    if index % 2 == 0 then
      first, second = second, first
    end
    local layout = console("float", {
      border = "none",
      panes = { { name = "primary", size = first }, { name = "detail", size = second } },
    })
    open_pair(layout)
    expect(
      "horizontal",
      layout:orientation(),
      size.label .. " enters horizontal at default 96 columns"
    )
    expect_orientation_steps(layout, {
      { 95, 20, "vertical" },
      { 95, 19, "single" },
      { 64, 23, "single" },
      { 63, 24, "single" },
      { 64, 24, "vertical" },
      { 60, 20, "vertical" },
      { 59, 20, "single" },
      { 64, 24, "vertical" },
      { 99, 24, "vertical" },
      { 100, 24, "horizontal" },
    })
    layout:destroy()
  end
end

function cases.layout_resolution_matrix()
  local border = { "+", "-", "+", "|", "+", "-", "+", "|" }
  for _, mode in ipairs(modes) do
    for _, row in ipairs({
      { 40, 12, "single" },
      { 60, 20, "single" },
      { 80, 24, "vertical" },
      { 70, 55, "vertical" },
      { 120, 40, "horizontal" },
      { 220, 65, "horizontal" },
      { 320, 80, "horizontal" },
      { 80, 24, "vertical", "unicode" },
      { 80, 24, "vertical", "nerd" },
    }) do
      local cols, rows, orientation, preset = unpack(row)
      vim.o.termguicolors = not preset
      vim.o.ambiwidth = preset and "double" or "single"
      new_grid(cols, rows)
      local layout = console(mode, { border = border, icons = preset })
      local label = ("%s %dx%d %s"):format(mode, cols, rows, preset or "ascii")
      expect(true, layout:open(), label .. " opens")
      expect(orientation, layout:orientation(), label .. " selects the expected orientation")
      local visible = 0
      for _, name in ipairs({ "primary", "detail" }) do
        local winid = layout:winid(name)
        if winid then
          visible = visible + 1
          local config = api.nvim_win_get_config(winid)
          assert(
            api.nvim_win_get_width(winid) > 0 and api.nvim_win_get_height(winid) > 0,
            label .. " has a positive interior"
          )
          if mode == "float" then
            expect(border, config.border, label .. " retains the configured border")
          else
            expect("", config.relative, label .. " keeps an ordinary split")
            expect(nil, config.border, label .. " split has no float border")
          end
        end
      end
      expect(orientation == "single" and 1 or 2, visible, label .. " shows the expected panes")
      layout:destroy()
    end
  end
end

function cases.layout_last_ordinary_window_with_float()
  new_grid(120, 40)
  local tab = api.nvim_get_current_tabpage()
  local layout, closes = console("split", { orientation = "single" })
  expect(true, layout:open(), "single split layout opens")
  local primary = assert(layout:winid("primary"))
  local owned_buf = layout:pane("primary"):bufnr()
  for _, sibling in ipairs(ordinary_windows(tab)) do
    if sibling ~= primary then
      api.nvim_win_close(sibling, true)
    end
  end
  local float_buf = api.nvim_create_buf(false, true)
  local float = api.nvim_open_win(float_buf, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 8,
    height = 3,
    border = "none",
  })
  expect({ primary }, ordinary_windows(tab), "E444 fixture has one ordinary window")
  expect(2, #api.nvim_tabpage_list_wins(tab), "E444 fixture also contains a float")
  expect(1, #api.nvim_list_tabpages(), "E444 fixture has only one tabpage")
  local closed
  api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(primary),
    once = true,
    callback = function(ev)
      closed = tonumber(ev.match)
    end,
  })
  layout:close()
  scheduled_checkpoint()
  expect_closed_layout(layout)
  expect(false, api.nvim_win_is_valid(primary), "original Devon split closes physically")
  expect(primary, closed, "WinClosed fires for the original Devon split")
  expect(1, closes(), "protecting the sole ordinary window closes the layout once")
  local remaining = ordinary_windows(tab)
  expect(1, #remaining, "the ordinary window has a replacement")
  local replacement = api.nvim_win_get_buf(remaining[1])
  assert(replacement ~= owned_buf, "the replacement hands back the owned buffer")
  expect({ "" }, lines(replacement), "E444 replacement displays a blank buffer")
  expect(false, vim.wo[remaining[1]].winfixbuf, "E444 replacement has no Devon pin")
  expect(float_buf, api.nvim_win_get_buf(float), "the unrelated float survives the replacement")
  layout:destroy()
end

function cases.layout_attach_closing_a_pane_rolls_back_open()
  for _, mode in ipairs(modes) do
    local host = new_grid(120, 40)
    local layout, closes
    local ids, disposals, detaches = {}, 0, 0
    local should_close = true
    local widget = {
      attach = function(_, ctx)
        expect(false, layout:is_open(), "layout stays uncommitted during initial attach")
        ids = { assert(layout:winid("primary")), assert(ctx.winid) }
        ctx.on_dispose(function()
          disposals = disposals + 1
        end)
        if should_close then
          api.nvim_win_close(ids[1], true)
        end
      end,
      detach = function()
        detaches = detaches + 1
      end,
      destroy = function() end,
    }
    layout, closes = console(mode, {
      panes = { { name = "primary" }, { name = "detail", widget = widget } },
    })
    for attempt = 1, 2 do
      expect(false, layout:open(), mode .. " refuses to open with a missing primary pane")
      expect_closed_layout(layout)
      for _, id in ipairs(ids) do
        expect(false, api.nvim_win_is_valid(id), mode .. " rollback closes each pane window")
      end
      expect({ host }, api.nvim_list_wins(), mode .. " rollback preserves the host window")
      expect(attempt, disposals, mode .. " rollback disposes the widget context")
      expect(attempt, detaches, mode .. " rollback detaches the widget")
      for _, name in ipairs({ "primary", "detail" }) do
        expect({}, mapping(layout:pane(name):bufnr(), "q"), mode .. " rollback removes close maps")
      end
      expect(0, closes(), mode .. " uncommitted layout emits no close")
    end
    should_close = false
    open_pair(layout)
    layout:destroy()
  end
end

function cases.layout_conflicting_root()
  local diagnostic = expect_error("conflicting layout root", function()
    console("float", { root = {} })
  end, "root")
  contains(diagnostic, "panes", "root and panes are mutually exclusive")
end

-- T020, Scenario B: fit preflight and rollback.

function cases.layout_preflights_all_panes_before_opening()
  local area, rejected
  with_available_area("float", function(opts)
    if opts.role == "detail" then
      rejected = rejected + 1
      return area
    end
  end, function()
    local native_opens = 0
    with_replacement(api, "nvim_open_win", function(open)
      return function(...)
        native_opens = native_opens + 1
        return open(...)
      end
    end, function()
      for _, size in ipairs({ { 0, 1 }, { 1, 0 } }) do
        area = { avail_width = size[1], avail_height = size[2] }
        rejected = 0
        local layout, closes = console("float", { orientation = "horizontal", border = "single" })
        expect_silent_refusal(function()
          expect(false, layout:open(), "zero-axis detail preflight declines the whole layout")
          expect_closed_layout(layout)
        end)
        assert(rejected > 0, "preflight reaches the constrained second pane")
        expect(0, native_opens, "no pane opens before the all-pane preflight passes")
        expect(0, closes(), "fit refusal emits no on_close")
        layout:destroy()
      end
    end)
  end)
end

function cases.layout_one_by_one_rescue()
  with_available_area("float", function()
    return { avail_width = 1, avail_height = 1 }
  end, function()
    local layout = console("float", { orientation = "single", border = "single", title = "Tiny" })
    expect(true, layout:open(), "single layout opens at its 1x1 rescue boundary")
    expect(true, layout:is_open(), "rescued layout publishes open state")
    local winid = assert(layout:winid("primary"))
    local config = api.nvim_win_get_config(winid)
    expect({ 1, 1 }, { config.width, config.height }, "rescued pane has exact 1x1 interior")
    assert(config.border == "none", "rescued layout uses a borderless float")
    expect("", vim.wo[winid].winbar, "rescued layout omits chrome on one row")
    expect(nil, layout:winid("detail"), "single layout preflights only its visible pane")
    layout:destroy()
  end)
end

function cases.layout_pane_two_failure_rolls_back()
  new_grid(120, 40)
  devon.setup()
  local attempts, first_win = 0, nil
  local fault = "injected pane-2 open failure"
  with_replacement(api, "nvim_open_win", function(open)
    return function(...)
      attempts = attempts + 1
      if attempts == 2 then
        assert(api.nvim_win_is_valid(first_win), "the first pane is live at the point of failure")
        error(fault)
      end
      first_win = open(...)
      return first_win
    end
  end, function()
    local layout, closes = console("float", { orientation = "horizontal" })
    local before = editor_state()
    expect_error("layout propagates the pane-2 configuration error", function()
      layout:open()
    end, fault)
    scheduled_checkpoint()
    expect(2, attempts, "failure is injected after acquiring pane 1")
    expect_closed_layout(layout)
    expect(false, api.nvim_win_is_valid(first_win), "rollback closes pane 1")
    expect(before, editor_state(), "rollback leaks no native windows or autocmds")
    expect(0, closes(), "rollback emits no close for a layout that never opened")
    open_pair(layout)
    layout:destroy()
  end)
end

-- T020, Scenario D: action ownership on a shared buffer.

local function action(key, callback, opts)
  return vim.tbl_extend("force", { key = key, desc = "Run " .. key, fn = callback }, opts or {})
end

local function shared_windows(bufnr)
  local first = api.nvim_get_current_win()
  api.nvim_win_set_buf(first, bufnr)
  local second = api.nvim_open_win(bufnr, false, { win = first, split = "right" })
  return first, second
end

local function with_input(work)
  local tests = vim.fs.dirname(fn.fnamemodify(arg[0], ":p"))
  dofile(tests .. "/helpers/attached_ui.lua").run(work)
end

function cases.moved_pane_rejects_old_operations()
  with_input(function(ui)
    ui.resize(160, 40)
    for _, route in ipairs({ "new", "same", "mapping", "methods" }) do
      ui.exec(
        [[
        local api,d=vim.api,require("devon")
        local route=...
        local host=api.nvim_get_current_win()
        vim.cmd.tabnew()
        local target=api.nvim_get_current_win()
        vim.cmd.tabprevious()
        local original = api.nvim_create_buf(true,false)
        user=route=="same" and original or api.nvim_create_buf(true,false)
        api.nvim_buf_set_lines(user,0,-1,true,{"first","second"})
        hits,closed,done=0,0,false
        l=d.layout.new({mode="split",panes={
          {name="primary",role="code",bufnr=original,
            actions={{key="j",fn=function() hits=hits+1 end}}},
          {name="detail"}},on_close=function() closed=closed+1 end})
        assert(l:open() and l:focus("primary"))
        local p=l:pane("primary")
        id=p:winid()
        api.nvim_set_current_win(host)
        if route=="mapping" then vim.keymap.set("n","j","G",{buffer=user}) end
        vim.keymap.set("n","<F4>",function()
          api.nvim_win_set_config(id,{split="right",win=target})
          api.nvim_win_set_buf(id,user)
          api.nvim_win_set_cursor(id,{1,0})
          if route=="methods" then
            result={p:set_buf(original,{attachment="borrowed_readonly"}),p:focus(),api.nvim_get_current_win()==host}
          else
            api.nvim_set_current_win(id)
          end
          done=true
        end,{buffer=true})
      ]],
        route
      )
      ui.input(route == "methods" and "<F4>" or "<F4>j")
      ui.eventually("release moved pane", "return {done and closed==1, {done,closed}}")
      if route == "methods" then
        expect({ false, false, true }, ui.exec("return result"), "stale operations")
      end
      expect(
        { 0, true, route == "methods" and 1 or 2 },
        ui.exec([[
        return {hits,vim.api.nvim_win_get_buf(id)==user,vim.api.nvim_win_get_cursor(id)[1]}
      ]]),
        route
      )
      ui.exec(
        [[
        l:destroy()
        assert(closed==1)
        if ...=="mapping" then assert(vim.fn.maparg("j","n")=="G") end
        vim.cmd("tabonly!")
      ]],
        route
      )
    end
  end)
end

function cases.moved_during_detach()
  with_input(function(ui)
    for _, size in ipairs({ { 60, 14 }, { 80, 40 } }) do
      ui.resize(160, 40)
      ui.exec([[
        local api=vim.api
        local host=api.nvim_get_current_win()
        vim.cmd.tabnew()
        local target=api.nvim_get_current_win()
        vim.cmd.tabprevious()
        local user=api.nvim_create_buf(true,false)
        api.nvim_buf_set_lines(user,0,-1,true,{"first","second"})
        local widget={attach=function() end, destroy=function() end}
        moves=0
        function widget:detach(ctx)
          if ctx.winid~=id then return end
          moves=moves+1
          api.nvim_win_set_config(id,{split="right",win=target})
          api.nvim_win_set_buf(id,user)
          api.nvim_win_set_cursor(id,{2,1})
          assert(api.nvim_win_get_buf(id)==user)
        end
        l=require("devon").layout.new({mode="split",panes={{name="primary"},
          {name="detail",role="code",bufnr=0,widget=widget}}})
        assert(l:open() and l:focus("primary"))
        id=l:winid("detail")
        api.nvim_set_current_win(host)
        function check()
          assert(moves==1 and api.nvim_win_is_valid(id),"released window was closed")
          assert(api.nvim_get_current_win()==host and api.nvim_win_get_buf(id)==user)
          assert(vim.deep_equal(api.nvim_win_get_cursor(id),{2,1}))
          assert(not l:winid("detail"))
        end
      ]])
      ui.resize(unpack(size))
      ui.eventually("detach during reflow", "return {moves>0}")
      ui.exec("check()")
      ui.resize(160, 40)
      ui.eventually("resize after transfer", "return {vim.o.columns == 160}")
      ui.exec("l:destroy(); check(); vim.cmd('tabonly!')")
    end
  end)
end

function cases.float_geometry_preserves_host_surfaces()
  with_input(function(ui)
    ui.resize(80, 24)
    for _, field in ipairs({ "title", "footer", "clear" }) do
      ui.exec(
        [[
        local api, d = vim.api, require("devon")
        local field = ...
        local clear = field == "clear"
        if clear then field = "title" end
        w = d.win.new("float", { width = 24, height = 10, icons = "ascii",
          border = "single", title = "Devon title", footer = "Devon footer" })
        id = assert(w:open())
        api.nvim_win_set_config(id, clear and { title = "" } or { [field] = "Host", [field .. "_pos"] = "center" })
        vim.o.ambiwidth = "double"
        d.theme.resolve_icons("nerd")
        diagnostics = d.theme.diagnostics()
        assert(#diagnostics > 0)
        function inspect()
          local c = api.nvim_win_get_config(id)
          assert(w:winid() == id)
          if clear then
            assert(c.title == nil, vim.inspect(c))
          else
            assert(c[field][1][1] == "Host" and c[field .. "_pos"] == "center", vim.inspect(c))
          end
          assert(vim.deep_equal(diagnostics, d.theme.diagnostics()))
          local other = field == "title" and "footer" or "title"
          local text = c[other][1][1]
          assert(vim.fn.strdisplaywidth(text) <= c.width and (c.width < 24 or text == "Devon " .. other))
          return {c.col, c.width}
        end
      ]],
        field
      )
      for _, cols in ipairs({ 100, 12, 80 }) do
        local before = ui.exec("return vim.api.nvim_win_get_config(id).col")
        ui.resize(cols, 24)
        ui.eventually(
          "move float",
          [[
          local c = vim.api.nvim_win_get_config(id)
          return { c.col ~= ..., c.col }
        ]],
          before
        )
        local size = ui.exec("return inspect()")
        expect(cols == 12 and 10 or 24, size[2], "actual float width")
      end
      ui.exec("vim.o.laststatus = 2")
      ui.resize(80, 3)
      ui.eventually(
        "borderless rescue",
        [[
        local c = vim.api.nvim_win_get_config(id)
        return { c.border == "none" and c.height == 1, c }
      ]]
      )
      ui.resize(80, 24)
      ui.eventually(
        "restore border",
        [[
        local c = vim.api.nvim_win_get_config(id)
        return { c.border ~= "none" and c.height == 10, c }
      ]]
      )
      ui.exec("inspect(); w:destroy(); vim.o.ambiwidth='single'")
    end
  end)
end

function cases.standalone_split_chrome_follows_resize()
  with_input(function(ui)
    ui.exec([[
      local api, d = vim.api, require("devon")
      function split(position, title)
        w = d.win.new("split", { position = position, title = title, help_key = false,
          width = 30, height = 12, attachment = "owned_editable" })
        id = assert(w:open())
        w:focus()
        buf = w:bufnr()
        if position == "below" then
          api.nvim_buf_set_lines(buf, 0, -1, true, { "1","2","3","4","5","6","7","8" })
        end
        tick = api.nvim_buf_get_changedtick(buf)
      end
      split("below", "Title")
    ]])
    local function check(bar, overflow)
      ui.eventually(
        bar,
        [[
        local expected, overflow = ...
        local api = vim.api
        assert(id == w:winid() and api.nvim_get_current_win() == id)
        assert(api.nvim_buf_get_changedtick(buf) == tick)
        local live = vim.wo[id].winbar
        return { overflow and live:find("%l/%L", 1, true) ~= nil or live == expected, live }
      ]],
        bar,
        overflow or false
      )
    end
    check("Title")
    ui.exec("vim.cmd('resize 4')")
    check("counter", true)
    ui.exec("vim.cmd('resize 12')")
    check("Title")
    ui.exec("w:destroy(); split('right', '12345678901234567890')")
    check("12345678901234567890")
    ui.exec("vim.cmd('vertical resize 8')")
    check("1234567>")
    ui.exec("vim.cmd('vertical resize 30')")
    check("12345678901234567890")
    ui.exec("vim.wo[id].winbar = 'Host'; vim.cmd('vertical resize 8')")
    ui.resize(132, 42)
    ui.eventually("resized", "return {vim.o.columns == 132 and vim.o.lines == 42}")
    check("Host")
    ui.exec("w:destroy()")
  end)
end

function cases.float_pair_resize_roundtrip()
  with_input(function(ui)
    for _, explicit in ipairs({ false, true }) do
      for _, first in ipairs({ 120, 80 }) do
        ui.resize(first, first == 120 and 40 or 24)
        ui.exec(
          [[
          local api, d, explicit = vim.api, require("devon"), ...
          vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, 1
          local rows = {}
          for i = 1, 120 do rows[i] = { id = tostring(i), cells = { label = "row " .. i } } end
          local function widget()
            local t = d.table.new({ show_header = false, columns = { { id = "label", title = "Label" } } })
            t:render(rows)
            return t
          end
          tables = { widget(), widget() }
          floats = d.layout.new({ mode = "float", border = "single", width = explicit and 64 or nil,
            height = explicit and 10 or nil, panes = {
              { name = "a", widget = tables[1] }, { name = "b", widget = tables[2] } } })
          assert(floats:open() and floats:focus("a"))
          ids = { floats:winid("a"), floats:winid("b") }
        ]],
          explicit
        )
        ui.eventually(
          "both tables committed",
          [[return { tables[1]:current_id(ids[1]) ~= nil
          and tables[2]:current_id(ids[2]) ~= nil }]]
        )
        -- Establish both displayed views before resizing. Back-to-back RPCs
        -- can otherwise clamp the old windows before the first WinScrolled.
        ui.exec([[
          scrolled = {}
          vim.api.nvim_create_autocmd("WinScrolled", {
            callback = function()
              for i, id in ipairs(ids) do
                if vim.v.event[tostring(id)] then
                  scrolled[i] = vim.api.nvim_win_call(id, vim.fn.winsaveview).topline
                end
              end
              return scrolled[1] == 32 and scrolled[2] == 67
            end,
          })
          for i, id in ipairs(ids) do
            assert(tables[i]:select_by_id(tostring(i*35), id))
            vim.api.nvim_win_call(id, function() vim.fn.winrestview({lnum=i*35, topline=i*35-3}) end)
          end
        ]])
        ui.eventually(
          "both float views displayed",
          "return {scrolled[1] == 32 and scrolled[2] == 67}"
        )
        for _, cols in ipairs({ first, 200 - first, first, 200 - first, first }) do
          ui.resize(cols, cols == 120 and 40 or 24)
          ui.eventually(
            "float allocation at " .. cols,
            [[
            local api, explicit, cols = vim.api, ...
            local wide = cols == 120
            local w = wide and 58 or (explicit and 64 or 66)
            local h = wide and (explicit and 10 or 30) or 9
            local ok = floats:orientation() == (wide and "horizontal" or "vertical")
              and api.nvim_get_current_win() == ids[1]
            local actual = { floats:orientation() }
            for i, id in ipairs(ids) do
              assert(id == floats:winid(i == 1 and "a" or "b"))
              local cfg = api.nvim_win_get_config(id)
              local row = wide and (explicit and 13 or 3) or (i-1)*11
              local col = wide and (i-1)*60 or (explicit and 7 or 6)
              local view = api.nvim_win_call(id, vim.fn.winsaveview)
              actual[i+1] = {cfg.row, cfg.col, cfg.width, cfg.height, view.topline, tables[i]:current_id(id)}
              ok = ok and cfg.row == row and cfg.col == col and cfg.width == w and cfg.height == h
                and api.nvim_win_get_width(id) == w and api.nvim_win_get_height(id) == h
                and tables[i]:current_id(id) == tostring(i*35) and view.topline == i*35-3
            end
            return { ok, actual }
          ]],
            explicit,
            cols
          )
        end
        ui.exec("floats:destroy(); tables[1]:destroy(); tables[2]:destroy()")
      end
    end
  end)
end

function cases.split_pair_resize_roundtrip()
  with_input(function(ui)
    for _, equal in ipairs({ false, true }) do
      for _, position in ipairs({ "right", "left" }) do
        ui.resize(120, 40)
        ui.exec(
          [[
          local api, d = vim.api, require("devon")
          local equal, position = ...
          vim.o.equalalways, vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = equal, 0, 0, 1
          local t = d.table.new({ show_header = false, columns = { { id = "label", title = "Label" } } })
          local rows = {}
          for i = 1, 120 do rows[i] = { id = tostring(i), cells = { label = "row " .. i } } end
          t:render(rows)
          local l = d.layout.new({ mode = "split", position = position,
            panes = { { name = "a", widget = t }, { name = "b" } } })
          pair = { host = api.nvim_get_current_win(), layout = l, widget = t }
          assert(l:open() and l:focus("a"))
          pair.a, pair.b = l:winid("a"), l:winid("b")
        ]],
          equal,
          position
        )
        ui.eventually(
          "table committed",
          [[
          return { pair.widget:current_id(pair.a) ~= nil, pair.widget:current_id(pair.a) }
        ]]
        )
        ui.exec([[
          assert(pair.widget:select_by_id("65", pair.a))
          vim.fn.winrestview({ lnum = 65, topline = 50 })
          pair.top = vim.fn.winsaveview().topline
          pair.height = vim.api.nvim_win_get_height(pair.a)
          vim.wo[pair.a].winfixheight = true
        ]])
        for _, cols in ipairs({ 120, 160, 200, 120 }) do
          ui.resize(cols, 40)
          ui.eventually(
            "two split allocations at " .. cols,
            [[
            local api, f, cols = vim.api, pair, ...
            local width = api.nvim_win_get_width
            local n = cols * 0.3
            assert(f.a == f.layout:winid("a") and f.b == f.layout:winid("b"))
            assert(api.nvim_get_current_win() == f.a and api.nvim_win_get_height(f.a) == f.height)
            local top = vim.fn.winsaveview().topline
            return { width(f.a) == n and width(f.b) == n and width(f.host) == cols - n*2 - 2
              and f.widget:current_id(f.a) == "65" and top == f.top,
              { width(f.host), width(f.a), width(f.b), top, f.top, f.widget:current_id(f.a) } }
          ]],
            cols
          )
        end
        ui.exec("pair.layout:destroy(); pair.widget:destroy()")
      end
    end
  end)
end

function cases.split_pair_fixed_near()
  with_input(function(ui)
    for _, route in ipairs({ "right", "left", "above", "below", "nested", "minimum" }) do
      local position = ({ nested = "right", minimum = "above" })[route] or route
      local horizontal = position == "right" or position == "left"
      local function resize(small)
        ui.resize(
          horizontal and not small and 200 or 120,
          not horizontal and not small and 80 or 40
        )
      end
      resize(false)
      ui.exec(
        [[
        local api, d = vim.api, require("devon")
        local position, horizontal, route = ...
        vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
        vim.o.equalalways = position == "left" or position == "below"
        local forward = position == "right" or position == "below"
        local t = d.table.new({ show_header = false, columns = { { id = "label", title = "Label" } } })
        local rows = {}
        for i = 1, 120 do rows[i] = { id = tostring(i), cells = { label = "row " .. i } } end
        t:render(rows)
        local near, far = { name = "near" }, { name = "far", widget = t }
        local l = d.layout.new({ mode = "split", position = position,
          orientation = horizontal and "horizontal" or "vertical",
          panes = forward and { near, far } or { far, near } })
        local host = api.nvim_get_current_win()
        assert(l:open() and l:focus("far"))
        pair = { layout = l, widget = t, near = l:winid("near"), far = l:winid("far"),
          size = horizontal and api.nvim_win_get_width or api.nvim_win_get_height }
        vim.wo[pair.near][horizontal and "winfixwidth" or "winfixheight"] = true
        if route == "minimum" then
          vim.o.winheight = 6
          vim.o.winminheight = 6
        elseif route == "nested" then
          pair.extra = api.nvim_open_win(api.nvim_win_get_buf(host), false, { split = "below", win = host })
        end
      ]],
        position,
        horizontal,
        route
      )
      ui.eventually("mounted table", "return { pair.widget:current_id(pair.far) ~= nil }")
      ui.exec([[
        assert(pair.widget:select_by_id("65", pair.far))
        vim.fn.winrestview({ lnum = 65, topline = 60 })
      ]])
      for _, small in ipairs({ false, true, false }) do
        resize(small)
        ui.eventually(
          route,
          [[
          local n, f = ...
          local p = pair
          local state = { p.size(p.near), p.size(p.far), vim.fn.winsaveview().topline,
            p.widget:current_id(p.far), vim.api.nvim_get_current_win() }
          return { vim.deep_equal(state, { n, f, 60, "65", p.far }), state }
        ]],
          horizontal and 60 or 23,
          horizontal and (small and 36 or 60) or (small and (route == "minimum" and 8 or 11) or 23)
        )
      end
      ui.exec([[
        pair.layout:destroy()
        pair.widget:destroy()
        if pair.extra then vim.api.nvim_win_close(pair.extra, true) end
      ]])
    end
  end)
end

function cases.split_pair_fixed_height()
  with_input(function(ui)
    for _, position in ipairs({ "above", "below" }) do
      ui.resize(120, 40)
      ui.exec(
        [[
        vim.o.equalalways, vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = false, 0, 0, 1
        local position = ...
        layout = require("devon").layout.new({ mode = "split", position = position,
          orientation = "vertical", panes = { {name = "a"}, {name = "b"} } })
        assert(layout:open())
        local a, b = layout:winid("a"), layout:winid("b")
        if position == "above" then near, far = b, a else near, far = a, b end
        vim.wo[far].winfixheight = true
      ]],
        position
      )
      for _, rows in ipairs({ 40, 60, 80, 40 }) do
        ui.resize(120, rows)
        ui.eventually(
          "keep fixed outer split",
          [[
          local expected = math.floor((... - 1) * 0.3)
          local size = vim.api.nvim_win_get_height
          return { size(near) == expected and size(far) == 11, { size(near), size(far) } }
        ]],
          rows
        )
      end
      ui.exec("layout:destroy()")
    end
  end)
end

function cases.layout_reservations()
  with_input(function(ui)
    ui.resize(80, 22)
    ui.exec([[
      vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=0,0,1
      local api=vim.api
      space={tab=api.nvim_get_current_tabpage(),host=api.nvim_get_current_win()}
      space.layout=require("devon").layout.new({
        mode="float",hysteresis=0,panes={{name="a"},{name="b"}},
      })
      assert(space.layout:open())
      space.id=space.layout:winid("a")
    ]])
    local function step(command, orientation)
      if command then
        ui.exec("vim.cmd(...)", command)
      end
      ui.eventually(
        command or "initial orientation",
        [[
        local f,api=space,vim.api
        local actual=f.layout:orientation()
        assert(f.layout:winid("a")==f.id)
        return {actual==... and (f.layout:winid("b")==nil)==(actual=="single"),
          {actual,vim.o.cmdheight,vim.o.laststatus,vim.o.showtabline}}
      ]],
        orientation
      )
    end
    step(nil, "vertical")
    step("set cmdheight=4", "single")
    step("set cmdheight=1", "vertical")
    step("set laststatus=2 showtabline=2", "single")
    step("set laststatus=0", "vertical")
    step("set showtabline=1 laststatus=2", "vertical")
    step("tabnew", "single")
    step("tabclose", "vertical")
    ui.exec("vim.api.nvim_set_current_win(space.host)")
    step("set showtabline=2 laststatus=1", "vertical")
    step("vsplit", "single")
    step("close", "vertical")
    ui.exec([[
      local f=space
      f.split=require("devon").split({position="right",enter=false})
      assert(f.split:open())
    ]])
    step(nil, "single")
    ui.exec([[
      local f=space
      assert(f.split:hide())
      assert(vim.fn.winlayout()[1]=="leaf")
      assert(vim.api.nvim_win_get_height(f.host)==20)
    ]])
    step(nil, "vertical")
    ui.exec("assert(space.split:show())")
    step(nil, "single")
    ui.exec("space.split:destroy()")
    step(nil, "vertical")
    ui.exec([[
      vim.o.cmdheight=4
      vim.cmd.tabnew()
    ]])
    step(nil, "single")
    ui.exec("vim.cmd.tabclose(); vim.o.cmdheight=1")
    step(nil, "vertical")
    ui.exec([[
      local f=space
      vim.o.cmdheight=4
      f.layout:destroy()
      vim.o.cmdheight=1
    ]])
    ui.eventually(
      "destroyed layout stays closed",
      [[
      return {not space.layout:is_open() and #vim.api.nvim_list_wins()==1 and vim.v.errmsg=="",vim.v.errmsg}
    ]]
    )
  end)
end

function cases.layout_reservation_moves_origin()
  with_input(function(ui)
    ui.resize(80, 22)
    ui.exec([[
      local api, d = vim.api, require("devon")
      vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, 1
      local host = api.nvim_get_current_win()
      local popup = d.win.new("float", { enter = false, width = 24, height = 23, border = "none" })
      local id = assert(popup:open())
      local count = 0
      local widget = { attach = function() end, detach = function() end, destroy = function() end,
        on_resize = function() count = count + 1 end }
      local code, lines = api.nvim_create_buf(false, true), {}
      for i = 1, 90 do lines[i] = tostring(i) end
      api.nvim_buf_set_lines(code, 0, -1, false, lines)
      local layout = d.layout.new({ mode = "float", hysteresis = 0, panes = {
        { name = "main", widget = widget }, { name = "detail", role = "code", bufnr = code },
      } })
      assert(layout:open())
      local main, detail = assert(layout:winid("main")), assert(layout:winid("detail"))
      api.nvim_win_call(detail, function() vim.fn.winrestview({ lnum = 40, topline = 37 }) end)
      local function view() return api.nvim_win_call(detail, vim.fn.winsaveview) end
      local original = view()
      function move_bar(row, through_user)
        local function change()
          vim.o.laststatus = row == 1 and 0 or 2
          vim.o.showtabline = row == 1 and 2 or 0
        end
        count = 0
        if through_user then
          api.nvim_create_autocmd("User", { pattern = "MoveBar", once = true, callback = change })
          api.nvim_exec_autocmds("User", { pattern = "MoveBar" })
        else
          change()
        end
      end
      function aligned(row, expected)
        local function top(w) return api.nvim_win_get_position(w)[1] end
        local function cfg(w) return api.nvim_win_get_config(w) end
        local live = view()
        assert(popup:winid() == id and layout:winid("main") == main and layout:winid("detail") == detail)
        assert(api.nvim_get_current_win() == main and layout:orientation() == "vertical")
        assert(live.lnum == original.lnum and live.topline == original.topline)
        local actual = { top(host), top(id), top(main), cfg(id).row, cfg(main).row,
          cfg(id).height, api.nvim_win_get_height(id), count }
        return { vim.deep_equal(actual, { row, row, row, row, row, 20, 20, expected }), actual }
      end
      function release() layout:destroy(); popup:destroy() end
    ]])
    ui.eventually("initial placement", "return aligned(0, 0)")
    for _, through_user in ipairs({ false, true }) do
      for _, row in ipairs({ 1, 0 }) do
        ui.exec("move_bar(...)", row, through_user)
        ui.eventually("same-height reservation moved", "return aligned(...)", row, 1)
        ui.exec("for i=1,3 do vim.api.nvim_exec_autocmds('SafeState', {}) end")
        ui.eventually("stable placement", "return aligned(...)", row, 1)
      end
    end
    ui.exec("release()")
  end)
end

function cases.quiet_cmdheight_change()
  with_input(function(ui)
    ui.resize(80, 22)
    ui.exec([[
      local api, d = vim.api, require("devon")
      vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
      local popup = d.win.new("float", {enter=false, height=23, width=24, border="none"})
      local id = assert(popup:open())
      local count = 0
      local widget = {attach=function() end, detach=function() end, destroy=function() end,
        on_resize=function() count=count+1 end}
      local layout = d.layout.new({mode="float", hysteresis=0,
        panes={{name="main",widget=widget},{name="detail"}}})
      assert(layout:open())
      local main = assert(layout:winid("main"))
      local lines = {}
      for i=1,80 do lines[i]=tostring(i) end
      local buf = api.nvim_win_get_buf(id)
      vim.bo[buf].modifiable=true
      api.nvim_buf_set_lines(buf,0,-1,false,lines)
      vim.bo[buf].modifiable=false
      api.nvim_win_call(id,function() vim.fn.winrestview({lnum=40,topline=34}) end)
      function check_height(height, ignored)
        local view = api.nvim_win_call(id,vim.fn.winsaveview)
        assert(view.lnum==40 and view.topline==34 and vim.o.eventignore==ignored,vim.inspect({view,vim.o.eventignore,ignored}))
        assert(popup:winid()==id and layout:winid("main")==main and api.nvim_get_current_win()==main)
        local got = {api.nvim_win_get_height(id), layout:orientation()}
        return {vim.deep_equal(got,{22-height,height==1 and "vertical" or "single"}),got,count}
      end
      function change_height(value,ignored)
        vim.o.eventignore=ignored
        api.nvim_create_autocmd("User",{pattern="ChangeHeight",once=true,
          callback=function() vim.o.cmdheight=value end})
        api.nvim_exec_autocmds("User",{pattern="ChangeHeight"})
      end
      function release() layout:destroy(); popup:destroy() end
    ]])
    ui.eventually("initial placement", 'return check_height(1,"")')
    for _, ignored in ipairs({ "WinResized", "" }) do
      for _, value in ipairs({ 4, 1 }) do
        ui.exec("change_height(...)", value, ignored)
        vim.wait(100)
        ui.exec('check_height(...); vim.o.eventignore=""; vim.cmd("redraw!")', value, ignored)
        vim.wait(100)
        local result = ui.exec('return check_height(...,"")', value)
        assert(result[1], vim.inspect(result))
        ui.exec("for i=1,3 do vim.api.nvim_exec_autocmds('SafeState', {}) end")
        assert(vim.deep_equal(result, ui.exec('return check_height(...,"")', value)))
      end
    end
    ui.exec("release()")
  end)
end

function cases.quiet_status_change()
  with_input(function(ui)
    ui.resize(80, 21)
    ui.exec([[
      local api,d=vim.api,require("devon")
      vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=1,0,1
      local host=api.nvim_get_current_win()
      local popup=d.win.new("float",{enter=false,width=24,height=22,border="none"})
      local id=assert(popup:open())
      local relative=d.popup({relative="win",win=host,enter=false,border="none",
        width={ratio=1},height={ratio=1}})
      local relative_id=assert(relative:open())
      local buf=api.nvim_win_get_buf(id)
      vim.bo[buf].modifiable=true
      api.nvim_buf_set_lines(buf,0,-1,false,vim.fn["repeat"]({"line"},80))
      vim.bo[buf].modifiable=false
      api.nvim_win_call(id,function() vim.fn.winrestview({lnum=40,topline=34}) end)
      local count=0
      local widget={attach=function() end,detach=function() end,destroy=function() end,
        on_resize=function() count=count+1 end}
      local layout=d.layout.new({mode="float",hysteresis=0,
        panes={{name="main",widget=widget},{name="detail"}}})
      assert(layout:open())
      local main=layout:winid("main")
      local focus,side=main,nil
      function toggle(route)
        local function change()
          if side then api.nvim_win_close(side,true); side=nil
          else side=api.nvim_open_win(api.nvim_win_get_buf(host),false,{split="right",win=host}) end
        end
        if route=="normal" then change(); return end
        if route=="background" and not side then
          vim.cmd.tabnew()
          focus=api.nvim_get_current_win()
        end
        vim.o.eventignore="WinResized"
        api.nvim_create_autocmd("User",{pattern="ChangeSplit",once=true,callback=change})
        api.nvim_exec_autocmds("User",{pattern="ChangeSplit"})
      end
      function placement()
        local view=api.nvim_win_call(id,vim.fn.winsaveview)
        assert(view.lnum==40 and view.topline==34 and popup:winid()==id)
        assert(api.nvim_get_current_win()==focus and layout:winid("main")==main)
        assert(vim.o.laststatus==1 and vim.o.showtabline==0 and vim.o.cmdheight==1)
        -- Neovim can defer resizing a background leaf until tab entry.
        local tab=api.nvim_win_get_tabpage(host)
        assert((vim.fn.winlayout(api.nvim_tabpage_get_number(tab))[1]=="leaf")==(side==nil))
        if tab==api.nvim_get_current_tabpage() then
          assert(api.nvim_win_get_height(host)==(side and 19 or 20))
          assert(api.nvim_win_get_height(relative_id)==api.nvim_win_get_height(host))
          assert(api.nvim_win_get_width(relative_id)==api.nvim_win_get_width(host))
        end
        assert(relative:winid()==relative_id)
        return {api.nvim_win_get_height(id),layout:orientation(),count}
      end
    ]])
    for _, route in ipairs({ "quiet", "normal", "background" }) do
      for _, open in ipairs({ true, false }) do
        ui.exec("toggle(...)", route)
        vim.wait(100)
        expect(
          route == "normal" and "" or "WinResized",
          ui.exec([[
          local old=vim.o.eventignore
          vim.o.eventignore=""
          vim.cmd("redraw!")
          return old
        ]]),
          route
        )
        vim.wait(100)
        local got = ui.exec("return placement()")
        local height = open and 19 or 20
        expect({ height, open and "single" or "vertical" }, { got[1], got[2] }, route)
        ui.exec("for i=1,3 do vim.api.nvim_exec_autocmds('SafeState',{}) end")
        expect(got, ui.exec("return placement()"), "steady " .. route)
      end
    end
  end)
end

function cases.layout_background_height()
  with_input(function(ui)
    ui.resize(80, 22)
    ui.exec([[
      vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=0,0,1
      local api=vim.api
      local buf=api.nvim_create_buf(false,true)
      api.nvim_buf_set_lines(buf,0,-1,false,{"first","selected","last"})
      space={tab=api.nvim_get_current_tabpage(),layout=require("devon").layout.new({
        mode="float", hysteresis=0, panes={{name="a"},{name="b",role="code",bufnr=buf}},
      })}
      local f=space
      assert(f.layout:open())
      f.id=assert(f.layout:winid("b"))
      api.nvim_win_set_cursor(f.id,{2,0})
      vim.cmd.tabnew()
      f.other=api.nvim_get_current_win()
      vim.o.cmdheight=6
    ]])
    ui.resize(81, 22)
    ui.eventually("background resize settles", [[return {vim.o.columns==81}]])
    ui.exec([[
      local f,api=space,vim.api
      assert(api.nvim_get_current_win()==f.other and f.layout:winid("b")==f.id,"background detail lost")
      assert(api.nvim_win_get_cursor(f.id)[1]==2,"background selection lost")
      if api.nvim_get_option_info2("cmdheight",{}).scope=="tab" then
        vim.o.eventignore="WinResized"
        api.nvim_create_autocmd("User",{pattern="BackgroundHeight",once=true,callback=function()
          api.nvim_set_option_value("cmdheight",4,{tab=f.tab})
        end})
        api.nvim_exec_autocmds("User",{pattern="BackgroundHeight"})
      end
    ]])
    ui.eventually(
      "background change before entry",
      [[
      local f,api=space,vim.api
      assert(api.nvim_get_current_win()==f.other and vim.o.cmdheight==6)
      return {vim.o.eventignore=="" or f.layout:orientation()=="single"}
    ]]
    )
    ui.exec([[
      local f,api=space,vim.api
      vim.o.eventignore=""
      api.nvim_set_current_tabpage(f.tab)
    ]])
    ui.eventually(
      "target page setting restored",
      [[
      local f=space
      local separate=vim.api.nvim_get_option_info2("cmdheight",{}).scope=="tab"
      return { f.layout:orientation()==(separate and "single" or "vertical"),{f.layout:orientation(),vim.o.cmdheight} }
    ]]
    )
    ui.exec("vim.o.cmdheight=1")
    ui.eventually(
      "background detail restored",
      [[
      local id=space.layout:winid("b")
      return {id~=nil and vim.api.nvim_win_get_cursor(id)[1]==2,id}
    ]]
    )
    ui.exec("space.layout:destroy()")
  end)
end

function cases.relative_popup_anchor_changes_tabs()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      host = api.nvim_get_current_win()
      vim.cmd.tabnew()
      target = api.nvim_get_current_win()
      vim.cmd.tabprevious()
      vim.cmd.vsplit()
      anchor = api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      popup = require("devon").popup({ relative = "win", owner_win = anchor, enter = false,
        border = "none", width = { ratio = 1 }, height = { ratio = 1 } })
      id = assert(popup:open())
      initial = api.nvim_win_get_width(id)
      vim.v.errmsg = ""
      api.nvim_win_set_config(anchor, { split = "right", win = target })
    ]])
    ui.resize(160, 40)
    ui.eventually(
      "anchor outside tab",
      [[
      local api = vim.api
      assert(vim.v.errmsg == "", vim.v.errmsg)
      assert(api.nvim_get_current_win() == host and popup:winid() == id)
      return { vim.o.columns == 160 and api.nvim_win_get_width(id) == initial }
    ]]
    )
    ui.exec([[
      local api = vim.api
      assert(vim.v.errmsg == "", vim.v.errmsg)
      local ok, err = pcall(popup.update, popup, { owner_win = target })
      assert(not ok and err:find("outside its tabpage", 1, true))
      api.nvim_win_set_config(anchor, { split = "right", win = host })
      api.nvim_win_call(anchor, function() vim.cmd("vertical resize 45") end)
    ]])
    ui.eventually(
      "anchor returned",
      [[
      local api = vim.api
      assert(vim.v.errmsg == "", vim.v.errmsg)
      assert(api.nvim_get_current_win() == host and popup:winid() == id)
      return { api.nvim_win_get_width(id) == api.nvim_win_get_width(anchor) }
    ]]
    )
    ui.exec("vim.api.nvim_win_close(anchor, true)")
    ui.resize(120, 40)
    ui.eventually("anchor closed", "return {vim.o.columns == 120}")
    ui.exec("assert(vim.v.errmsg == '', vim.v.errmsg); popup:destroy()")
  end)
end

function cases.relative_popup_tracks_original_anchor()
  with_input(function(ui)
    ui.resize(120, 40)
    ui.exec([[
      local api, d = vim.api, require("devon")
      vim.o.equalalways = false
      local host = api.nvim_get_current_win()
      vim.cmd("rightbelow vsplit")
      vim.cmd("vertical resize 80")
      vim.cmd("belowright split")
      vim.cmd("resize 16")
      local anchor = api.nvim_get_current_win()
      f = { host = host, anchor = anchor, focus = anchor, popups = {} }
      for _, opts in ipairs({{owner_win = 0}, {anchor = 0}, {owner_win = anchor}, {}}) do
        local popup = d.popup(vim.tbl_extend("force", opts, {
          relative = "win", enter = false, border = "none",
          width = { ratio = 1 }, height = { ratio = 1 },
        }))
        table.insert(f.popups, { handle = popup, id = assert(popup:open()) })
      end
    ]])
    local function check(width, height)
      ui.eventually(
        "relative popup at " .. width .. "x" .. height,
        [[
        local api, w, h = vim.api, ...
        local sizes = {}
        assert(api.nvim_get_current_win() == f.focus)
        assert(api.nvim_win_get_width(f.anchor) == w and api.nvim_win_get_height(f.anchor) == h)
        local ready = true
        for _, entry in ipairs(f.popups) do
          local id = entry.id
          assert(id == entry.handle:winid() and api.nvim_win_get_config(id).win == f.anchor)
          local actual = { api.nvim_win_get_width(id), api.nvim_win_get_height(id) }
          table.insert(sizes, actual)
          ready = ready and vim.deep_equal(actual, { w, h })
        end
        return { ready, sizes }
      ]],
        width,
        height
      )
    end
    check(80, 16)
    for _, width in ipairs({ 40, 70 }) do
      ui.exec("vim.cmd('vertical resize ' .. ...)", width)
      check(width, 16)
    end
    ui.exec([[
      vim.cmd("resize 12")
      vim.api.nvim_set_current_win(f.host)
      f.focus = f.host
    ]])
    check(70, 12)
    ui.exec([[
      vim.cmd("aboveleft split")
      vim.cmd("resize 8")
      f.focus = vim.api.nvim_get_current_win()
    ]])
    check(70, 12)
    ui.exec("for _, entry in ipairs(f.popups) do entry.handle:destroy() end")
  end)

  with_input(function(ui)
    ui.resize(80, 24)
    ui.exec([[
      local api = vim.api
      vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight, vim.o.equalalways = 0, 0, 1, false
      local anchor = api.nvim_get_current_win()
      local popup = require("devon").popup({ relative = "win", enter = false, border = "none",
        width = { ratio = 1 }, height = { ratio = 1 } })
      local id = assert(popup:open())
      local b = api.nvim_win_get_buf(id)
      vim.bo[b].modifiable = true
      api.nvim_buf_set_lines(b, 0, -1, false, vim.fn["repeat"]({ "line" }, 100))
      vim.bo[b].modifiable = false
      api.nvim_win_call(id, function() vim.fn.winrestview({ lnum = 40, topline = 34 }) end)
      local original_view = api.nvim_win_call(id, vim.fn.winsaveview)
      local set_config, writes = api.nvim_win_set_config, 0
      api.nvim_win_set_config = function(win, cfg)
        if win == id and cfg.width then writes = writes + 1 end
        return set_config(win, cfg)
      end
      local side, unrelated
      function change_anchor(route)
        vim.o.eventignore = route == "normal" and "" or "WinResized"
        local function change()
          if side then
            api.nvim_win_close(side, true)
            side = nil
          else
            local cfg = route == "height" and { split = "below", height = 6 }
              or { split = "right", width = 25 }
            cfg.win = anchor
            side = api.nvim_open_win(0, false, cfg)
          end
        end
        if route == "user" or route == "height" then
          api.nvim_create_autocmd("User", { pattern = "DevonAnchorSplit", once = true, callback = change })
          api.nvim_exec_autocmds("User", { pattern = "DevonAnchorSplit" })
        else
          change()
        end
      end
      function change_unrelated()
        if unrelated then
          api.nvim_win_close(unrelated, true)
          unrelated = nil
        else
          unrelated = api.nvim_open_win(0, false, { split = "below", win = side, height = 5 })
        end
      end
      function anchor_placement()
        local cfg = api.nvim_win_get_config(id)
        assert(popup:winid() == id and cfg.win == anchor)
        assert(api.nvim_get_current_win() == anchor)
        assert(vim.deep_equal(original_view, api.nvim_win_call(id, vim.fn.winsaveview)))
        assert(vim.o.laststatus == 0 and vim.o.showtabline == 0 and vim.o.cmdheight == 1)
        assert(vim.o.equalalways == false)
        return { api.nvim_win_get_width(anchor), api.nvim_win_get_height(anchor),
          cfg.width, cfg.height, api.nvim_win_get_width(id), api.nvim_win_get_height(id),
          writes, vim.o.eventignore }
      end
      function release()
        api.nvim_win_set_config = set_config
        popup:destroy()
      end
    ]])
    local writes = 0
    local function check(width, height, ignored, label)
      expect(
        { width, height, width, height, width, height, writes, ignored },
        ui.exec("return anchor_placement()"),
        label
      )
    end
    check(80, 23, "", "initial anchor")
    for _, route in ipairs({ "direct", "user", "normal", "height" }) do
      local ignored = route == "normal" and "" or "WinResized"
      for _, open in ipairs({ true, false }) do
        local width = open and route ~= "height" and 54 or 80
        local height = open and route == "height" and 16 or 23
        ui.exec("change_anchor(...)", route)
        vim.wait(100)
        writes = writes + 1
        check(width, height, ignored, route .. " while waiting for resize")
        ui.exec('vim.o.eventignore = ""; vim.cmd("redraw!")')
        vim.wait(100)
        check(width, height, "", route .. " after redraw")
        if open and route ~= "height" then
          for _ = 1, 2 do
            ui.exec("change_unrelated()")
            vim.wait(25)
            check(width, height, "", route .. " unchanged anchor")
          end
        end
      end
    end
    ui.exec("release()")
  end)
end

function cases.first_open_in_temporary_tab()
  with_input(function(ui)
    ui.resize(80, 24)
    for _, route in ipairs({
      "execute",
      "vlua",
      "luaeval",
      "api",
      "call",
      "vimscript",
      "command",
      "cmd",
      "foreground",
      "direct",
      "inner",
      "outer",
      "resume",
      "mixed",
    }) do
      for _, explicit in ipairs({ false, true }) do
        local host = ui.exec(
          [[
        local api, d, explicit, route = vim.api, require("devon"), ...
        vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
        local tab, host = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
        local lines = {}
        for i = 1, 90 do lines[i] = tostring(i) end
        api.nvim_buf_set_lines(0, 0, -1, false, lines)
        vim.fn.winrestview({ lnum = 40, topline = 32 })
        local view = vim.fn.winsaveview()
        vim.cmd.tabnew()
        local other = api.nvim_get_current_win()
        vim.o.cmdheight = 6
        local separate = api.nvim_get_option_info2("cmdheight", {}).scope == "tab"
        local popup, layout, id, detail
        local function open()
          id = popup:open()
          popup:update({ title = "updated" })
          local opened = layout:open()
          if id then
            assert(api.nvim_win_get_config(id).height == 23 and api.nvim_win_get_height(id) == 23,
              route .. " first open borrowed command height")
          end
          if opened then
            assert(layout:orientation() == "vertical")
            detail = assert(layout:winid("detail"))
          end
          assert((id ~= nil) == opened)
        end
        local function borrowed()
          popup = d.win.new("float", { tabpage = explicit and tab or nil, enter = false,
            height = 23, width = 24, border = "none" })
          layout = d.layout.new({ mode = "float", hysteresis = 0,
            panes = { { name = "main" }, { name = "detail" } } })
          if route == "inner" or route == "mixed" then
            assert(coroutine.resume(coroutine.create(open)))
          else
            open()
          end
          assert(id or (not separate and #api.nvim_tabpage_list_wins(tab) == 1))
        end
        local function call() api.nvim_win_call(host, borrowed) end
        local code = "lua open_in_target()"
        local ex = ('win_execute(%d, "%s")'):format(host,code)
        local execute = {
          execute = function() vim.fn.win_execute(host,code) end,
          api = function() api.nvim_call_function("win_execute",{host,code}) end,
          call = function() vim.fn.call("win_execute",{host,code}) end,
          vimscript = function() vim.cmd("call "..ex) end,
          command = function() api.nvim_command("call "..ex) end,
          cmd = function() vim.cmd.call(ex) end,
          foreground = function()
            api.nvim_set_current_tabpage(tab)
            api.nvim_call_function("luaeval",{"open_in_target()"})
            assert(id and detail, "ordinary calls in the foreground must open immediately")
            api.nvim_set_current_win(other)
          end,
        }
        local function check_open()
          assert(api.nvim_get_current_win() == other and vim.o.cmdheight == 6)
          api.nvim_set_current_tabpage(tab)
          if not id then coroutine.wrap(open)() end
          assert(id and popup:winid() == id and api.nvim_win_get_config(id).height == 23)
          assert(api.nvim_win_get_height(id) == 23 and layout:orientation() == "vertical")
          assert(detail and layout:winid("detail") == detail)
          local live = api.nvim_win_call(host, vim.fn.winsaveview)
          assert(view.lnum == live.lnum and view.topline == live.topline)
          layout:destroy()
          popup:destroy()
          api.nvim_set_current_win(other)
          vim.cmd.tabclose()
          assert(api.nvim_get_current_win() == host and vim.o.cmdheight == 1)
        end
        if route=="vlua" or route=="luaeval" then
          open_in_target, finish_open = borrowed, check_open
          return host
        elseif execute[route] then
          open_in_target = borrowed
          execute[route]()
          open_in_target = nil
        elseif route == "outer" or route == "mixed" then
          coroutine.wrap(call)()
        elseif route == "resume" then
          assert(coroutine.resume(coroutine.create(call)))
        else
          call()
        end
        check_open()
      ]],
          explicit,
          route
        )
        if type(host) == "number" then
          local cmd = route == "vlua" and "call v:lua.open_in_target()"
            or "call luaeval('open_in_target()')"
          ui.rpc("nvim_exec2", ('call win_execute(%d, "%s")'):format(host, cmd), {})
          ui.exec("open_in_target=nil; finish_open(); finish_open=nil")
        end
      end
    end
  end)
end

function cases.popup_background_height()
  with_input(function(ui)
    ui.resize(80, 24)
    for _, route in ipairs({
      "call",
      "explicit call",
      "redirect call",
      "redirect return",
      "title",
      "explicit",
      "empty",
    }) do
      ui.exec(
        [[
        local api=vim.api
        vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=0,0,1
        local tab=api.nvim_get_current_tabpage()
        local owner=api.nvim_get_current_win()
        local buffer=api.nvim_create_buf(false,true)
        local lines={}
        for i=1,23 do lines[i]="R"..i end
        api.nvim_buf_set_lines(buffer,0,-1,false,lines)
        local route=...
        local popup=require("devon").popup({
          tabpage=route:find("explicit") and tab or nil,role="code",bufnr=buffer,enter=false,
          border="none",height=200,width=40,
        })
        local id=assert(popup:open())
        assert(api.nvim_win_get_height(id)==23)
        local layout=require("devon").layout.new({
          mode="float",border="none",height=200,width=12,panes={{name="a"}}
        })
        assert(layout:open())
        space={tab=tab,popup=popup,id=id,layout=layout,pane=layout:winid("a")}
        vim.cmd.tabnew()
        local other=api.nvim_get_current_win()
        vim.o.cmdheight=6
        if route:find("redirect") then
          local target=route=="redirect call" and api.nvim_get_current_tabpage() or tab
          api.nvim_create_autocmd("User",{pattern="RedirectTab",once=true,callback=function()
            api.nvim_set_current_tabpage(target)
          end})
          if route=="redirect call" then
            api.nvim_set_current_tabpage(tab)
            api.nvim_exec_autocmds("User",{pattern="RedirectTab"})
          end
        end
        local function update()
          popup:update(route=="empty" and {} or {title="updated"})
        end
        if route:find("call") then api.nvim_win_call(owner, update) else update() end
        assert(api.nvim_win_get_config(id).height==23,"popup borrowed foreground height")
        assert(api.nvim_win_get_config(id).height==23 and api.nvim_get_current_win()==other)
      ]],
        route
      )
      if route == "empty" then
        ui.resize(81, 24)
        ui.eventually(
          "background layout recomputed",
          [[
          local f,api=space,vim.api
          local cfg=api.nvim_win_get_config(f.pane)
          return {vim.o.columns==81 and cfg.height==23,cfg}
        ]]
        )
      end
      if route == "redirect return" then
        ui.exec([[
          local api=vim.api
          api.nvim_exec_autocmds("User",{pattern="RedirectTab"})
          vim.o.cmdheight=4
          space.popup:update({title="again"})
          assert(api.nvim_win_get_config(space.id).height==20,"missed return to foreground")
          vim.o.cmdheight=1
        ]])
      else
        ui.exec([[
          vim.api.nvim_set_current_tabpage(space.tab)
          assert(vim.api.nvim_win_get_height(space.id)==23, "wrong height on return to owner")
        ]])
      end
      ui.eventually(
        "background popup keeps its frame",
        [[
        local f,api=space,vim.api
        local cfg=api.nvim_win_get_config(f.id)
        local height=api.nvim_win_get_height(f.id)
        local line=vim.fn.screenstring(23,21)
        local paneheight=api.nvim_win_get_height(f.pane)
        return {f.popup:winid()==f.id and cfg.height==23 and height==23 and line=="R"
          and f.layout:winid("a")==f.pane and paneheight==23,{cfg,height,line,paneheight}}
      ]]
      )
      ui.exec("vim.o.cmdheight=5")
      ui.eventually(
        "standalone and managed floats reclaim actual room",
        [[
        local f,api=space,vim.api
        local sizes={api.nvim_win_get_height(f.id),api.nvim_win_get_height(f.pane)}
        return {vim.deep_equal(sizes,{19,19}),sizes}
      ]]
      )
      ui.exec("space.layout:destroy(); space.popup:destroy(); vim.cmd.tabonly()")
      ui.resize(80, 24)
    end
  end)
end

function cases.layout_native_q_in_unsubscribed_windows()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      local host = api.nvim_get_current_win()
      keys = { host = host, buf = api.nvim_get_current_buf(), closed = 0, insert = 0, recording = 0 }
      api.nvim_buf_set_lines(0, 0, -1, false, { "first", "a x b", "last" })
      keys.tick = api.nvim_buf_get_changedtick(0)
      api.nvim_create_autocmd("InsertEnter", { callback = function() keys.insert = keys.insert + 1 end })
      api.nvim_create_autocmd("RecordingEnter", { callback = function() keys.recording = keys.recording + 1 end })
      vim.cmd.tabedit()
      keys.borrower = require("devon").layout.new({
        mode = "split", panes = { { name = "code", role = "code", bufnr = keys.buf } },
      })
      assert(keys.borrower:open())
      keys.other = keys.borrower:winid("code")
      api.nvim_set_current_win(host)
      keys.layout = require("devon").layout.new({
        mode = "split", close_keys = { "q" },
        panes = { { name = "code", role = "code", bufnr = keys.buf } },
        on_close = function() keys.closed = keys.closed + 1 end,
      })
      assert(keys.layout:open() and keys.layout:focus("code"))
      keys.win = keys.layout:winid("code")
    ]])
    for index, target in ipairs({ "host", "other", "host", "win", "host" }) do
      ui.exec([[vim.api.nvim_set_current_win(keys[...])]], target)
      if target == "win" then
        ui.input("q")
        ui.eventually("explicit q closes once", [[return { keys.closed == 1, keys.closed }]])
      else
        ui.input("qalq")
        ui.eventually(
          "unsubscribed q records",
          [[
          local n = ...
          local f = keys
          local mode = vim.api.nvim_get_mode()
          assert(f.insert == 0 and vim.api.nvim_buf_get_changedtick(f.buf) == f.tick, "q edited code")
          assert(f.closed == (n == 5 and 1 or 0), "q closed the wrong window")
          return { f.recording == math.min(n, 4) and vim.fn.reg_recording() == "" and
                   vim.fn.getreg("a") == "l" and mode.mode == "n" and not mode.blocking,
                   { f.recording, f.closed, mode } }
        ]],
          index
        )
      end
    end
    ui.exec("assert(keys.borrower:is_open()); keys.layout:destroy(); keys.borrower:destroy()")
  end)
end

function cases.actions_redirect_back_to_subscriber()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      r = { host = api.nvim_get_current_win(), closed = 0, recorded = 0 }
      api.nvim_buf_set_lines(0, 0, -1, false, { "abc" })
      r.tick = api.nvim_buf_get_changedtick(0)
      api.nvim_create_autocmd("User", { pattern = "Redirect", callback = function()
        api.nvim_set_current_win(r.target)
      end })
      function r.redirect()
        api.nvim_exec_autocmds("User", { pattern = "Redirect" })
      end
      vim.keymap.set("n", "ZQ", r.redirect, { buffer = true })
      api.nvim_create_autocmd("RecordingEnter", { callback = function() r.recorded = r.recorded + 1 end })
      r.layout = require("devon").layout.new({
        mode = "split", close_keys = { "q" },
        panes = { { name = "code", role = "code", bufnr = 0 } },
        on_close = function() r.closed = r.closed + 1 end,
      })
    ]])
    for round = 1, 2 do
      ui.exec(
        [[
        assert(r.layout:open() and r.layout:focus("code"))
        r.target = r.host
        if ... == 1 then vim.api.nvim_set_current_win(r.host) else r.redirect() end
      ]],
        round
      )
      ui.input("qalq")
      ui.eventually(
        "unsubscribed key returned",
        [[
        return { r.recorded == ... and vim.fn.reg_recording() == "" and vim.fn.maparg("q", "n") == "", r.recorded }
      ]],
        round
      )
      ui.exec("r.target = r.layout:winid('code')")
      if round == 1 then
        ui.exec("r.redirect()")
        ui.input("q<Esc>")
      else
        ui.input("ZQq<Esc>")
      end
      ui.eventually(
        "first key closes only the subscriber",
        [[
        return { r.closed == ... and not r.layout:is_open(), { r.closed, r.recorded, vim.fn.mode(1) } }
      ]],
        round
      )
    end
    ui.exec([[
      r.layout:destroy()
      assert(r.recorded == 2 and vim.api.nvim_buf_get_changedtick(0) == r.tick)
      assert(vim.fn.maparg("q", "n") == "" and vim.fn.maparg("ZQ", "n", false, true).callback == r.redirect)
    ]])
  end)
end

function cases.actions_insert_redirect_same_input()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      r = { host = api.nvim_get_current_win(), hits = 0, listeners = vim.on_key() }
      vim.keymap.set("i", "k", "OLD", { buffer = true })
      r.layout = require("devon").layout.new({
        mode = "split",
        panes = { { name = "code", role = "code", bufnr = 0, actions = {
          { mode = "i", key = "j", fn = function() r.hits = r.hits + 1 end },
          { mode = "i", key = "k", fn = function() r.hits = r.hits + 1 end },
        } } },
      })
      assert(r.layout:open() and r.layout:focus("code"))
      r.pane = r.layout:winid("code")
      assert(vim.fn.maparg("j", "i", false, true).callback)
      api.nvim_set_current_win(r.host)
      assert(vim.fn.maparg("j", "i") == "")
      api.nvim_create_autocmd("User", { pattern = "Redirect", callback = function()
        api.nvim_set_current_win(api.nvim_get_current_win() == r.host and r.pane or r.host)
      end })
      vim.keymap.set("i", "<F4>", function()
        api.nvim_exec_autocmds("User", { pattern = "Redirect" })
      end, { buffer = true })
      api.nvim_create_autocmd("OptionSet", { pattern = "ignorecase", callback = function()
        if r.reading then return end
        api.nvim_set_current_win(api.nvim_get_current_win() == r.host and r.pane or r.host)
      end })
      vim.keymap.set("i", "<F6>", function()
        vim.o.ignorecase = not vim.o.ignorecase
      end, { buffer = true })
    ]])
    local function check(keys, target, hits, line)
      ui.input(keys)
      ui.eventually(
        keys,
        [[return { vim.api.nvim_get_current_win() == r[...] and vim.fn.mode() == "n" }]],
        target
      )
      expect({ hits, line }, ui.exec("return { r.hits, vim.fn.getline(1) }"), keys)
    end
    ui.exec([[
      vim.keymap.set("i", "<F5>", function()
        vim.api.nvim_create_autocmd("User", { pattern = "LateRedirect", once = true, callback = function()
          vim.api.nvim_set_current_win(r.pane)
        end })
        vim.api.nvim_exec_autocmds("User", { pattern = "LateRedirect" })
      end, { buffer = true })
    ]])
    for _, event in ipairs({ "InsertEnter", "ModeChanged" }) do
      for _, mode in ipairs({ "i", "R" }) do
        for _, target in ipairs({ "pane", "host" }) do
          ui.exec(
            [[
            local event, target = ...
            vim.api.nvim_create_autocmd(event, { once = true, callback = function()
              vim.api.nvim_set_current_win(r[target])
            end })
          ]],
            event,
            target
          )
          check(mode .. "j<Esc>", target, 1, target == "host" and "j" or "")
        end
        ui.exec("vim.api.nvim_set_current_line(''); r.hits = 0")
      end
    end
    for _, keys in ipairs({ "i<F6>", "R<F4>", "R<F6>" }) do
      check(keys .. "j<Esc>", "pane", 1, "")
      check(keys .. "j<Esc>", "host", 1, "j")
      ui.exec("vim.api.nvim_set_current_line(''); r.hits = 0")
    end
    ui.exec([[
      vim.keymap.set("i", "<F7>", function()
        r.reading = true
        vim.o.ignorecase = not vim.o.ignorecase
        vim.api.nvim_exec_autocmds("User", { pattern = "Read" })
        r.key = vim.fn.getcharstr()
        r.reading = false
      end, { buffer = true })
    ]])
    check("i<F7>x<Esc>", "host", 0, "")
    expect("x", ui.exec("return r.key"), "host reads only user input")
    check("i<F7>xk<Esc>", "host", 0, "OLD")
    ui.exec("vim.api.nvim_set_current_line('')")
    check("i<F5>j<Esc>", "pane", 1, "")
    ui.exec("vim.api.nvim_set_current_win(r.host); r.hits = 0")
    check("i<F4>j<Esc>", "pane", 1, "")
    check("i<F4>j<Esc>", "host", 1, "j")
    check("i<F4>k<Esc>", "pane", 2, "j")
    ui.exec("vim.api.nvim_set_current_win(r.host)")
    ui.input("i<F4>")
    ui.eventually(
      "split input",
      [[return { vim.fn.maparg("j", "i", false, true).callback ~= nil }]]
    )
    check("j<Esc>", "pane", 3, "j")
    ui.exec([[
      vim.api.nvim_set_current_win(r.host)
      vim.keymap.set("i", "j", "x", { buffer = true })
    ]])
    check("i<F4>j<Esc>", "pane", 3, "xj")
    ui.exec([[
      r.layout:destroy()
      assert(vim.fn.maparg("j", "i") == "x")
      assert(vim.on_key() == r.listeners)
    ]])
  end)
end

function cases.actions_command_redirect()
  with_input(function(ui)
    ui.exec([[
      local api=vim.api
      vim.o.timeout=false
      host=api.nvim_get_current_win()
      vim.cmd.vsplit()
      pane=api.nvim_get_current_win()
      vim.keymap.set("c","<F4>",function()
        api.nvim_exec_autocmds("User",{pattern="CommandSwitch"})
      end,{buffer=true})
      api.nvim_create_autocmd("User",{pattern="CommandSwitch",callback=function()
        api.nvim_set_current_win(api.nvim_get_current_win()==host and pane or host)
      end})
    ]])
    for _, mode in ipairs({ "c", "!" }) do
      for _, route in ipairs({ "control", "in", "out", "direct", "rebind", "detach" }) do
        ui.exec(
          [[
          local mode,route = ...
          vim.api.nvim_set_current_win((route=="out" or route=="direct") and pane or host)
          hits,sub = 0,nil
          if route~="control" then
            sub=require("devon").actions.attach(0,{{mode=mode,key="jk",fn=function() hits=hits+1 end}},
              {winid=pane,help_key=false})
            if route=="detach" then sub:detach() end
          end
          if route=="rebind" then vim.keymap.set("c","jk","USER",{buffer=true}) end
        ]],
          mode,
          route
        )
        local hit = route == "in" or route == "direct"
        ui.input(
          ":"
            .. (route == "direct" and "" or "<F4>")
            .. ((hit or route == "rebind") and "jk" or "j")
        )
        vim.wait(55)
        local state = ui.rpc("nvim_get_mode")
        if state.blocking then
          ui.input("<Esc>")
        end
        expect({ "c", false }, { state.mode, state.blocking }, mode .. " " .. route)
        expect(
          { hit and 1 or 0, hit and "" or (route == "rebind" and "USER" or "j"), route ~= "out" },
          ui.exec([[return {hits,vim.fn.getcmdline(),vim.api.nvim_get_current_win()==pane}]]),
          mode .. " " .. route
        )
        ui.input("<Esc>")
        ui.eventually("leave command line", [[return {vim.fn.mode()=="n"}]])
        ui.exec(
          [[
          if sub then sub:detach() end
          if ... == "rebind" then
            assert(vim.fn.maparg("jk","c")=="USER")
            vim.keymap.del("c","jk",{buffer=true})
          end
        ]],
          route
        )
      end
    end
  end)
end

function cases.actions_insert_redirect_while_typing()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      host = api.nvim_get_current_win()
      api.nvim_set_current_line("a")
      vim.cmd.vsplit()
      pane = api.nvim_get_current_win()
      vim.o.timeout = false
      function prepare(event, route)
        local reverse = route == "reverse"
        api.nvim_set_current_win(reverse and pane or host)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(0, {1,0})
        local side = api.nvim_open_win(0,false,{relative="editor", row=0, col=0,
          width=10, height=2, border="none"})
        hits, captured = 0, nil
        local sub = require("devon").actions.attach(0, {{mode="i",key="jk",
          fn=function() hits=hits+1 end}}, {winid=pane,help_key=false})
        if route == "detached" then sub:detach() end
        vim.keymap.set("i","<F4>",function()
          if event == "WinClosed" then api.nvim_win_close(side,true)
          else api.nvim_create_buf(true,true) end
        end,{buffer=true})
        api.nvim_create_autocmd(event,{once=true, callback=function()
          if route == "read" then captured = vim.fn.getcharstr() end
          if route ~= "stay" then api.nvim_set_current_win(reverse and host or pane) end
        end})
        function finish()
          sub:detach()
          if api.nvim_win_is_valid(side) then api.nvim_win_close(side,true) end
        end
      end
    ]])
    for _, event in ipairs({ "WinClosed", "BufAdd" }) do
      for _, route in ipairs({ "forward", "reverse", "stay", "read", "detached" }) do
        ui.exec("prepare(...)", event, route)
        ui.input("i")
        ui.eventually("already inserting", [[return {vim.fn.mode()=="i"}]])
        vim.wait(40)
        local hit = route == "forward" or route == "read"
        ui.input("<F4>" .. (route == "read" and "x" or "") .. (hit and "jk" or "j"))
        vim.wait(55)
        local blocked = ui.rpc("nvim_get_mode").blocking
        if blocked then
          ui.input("<Esc>")
        end
        expect(false, blocked, event .. " ordinary key")
        expect(
          {
            hit and 1 or 0,
            hit and "a" or "ja",
            hit or route == "detached",
            route == "read" and "x" or "",
          },
          ui.exec([[
          return {hits,vim.fn.getline(1),vim.api.nvim_get_current_win()==pane,captured or ""}
        ]]),
          event .. " " .. route
        )
        ui.input("<Esc>")
        ui.eventually("leave insert", [[return {vim.fn.mode()=="n"}]])
        ui.exec("finish()")
      end
    end
  end)
end

function cases.actions_insert_user_priority()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      pane = api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      vim.o.timeoutlen = 2000
      function setup_keys(timeout, short_first, global, route)
        vim.o.timeout = timeout
        local function bind(key, rhs, nowait)
          vim.keymap.set("i", key, rhs, { buffer = not global, nowait = nowait })
        end
        if short_first then bind("j", "SHORT", true) end
        bind("jk", "LONG", false)
        if not short_first then bind("j", "SHORT", true) end
        if route ~= "control" then
          sub = require("devon").actions.attach(0, {{mode="i",key="jl",fn=function() hits=hits+1 end}},
            {winid=pane,help_key=false})
        end
        hits = 0
      end
    ]])
    for _, timeout in ipairs({ false, true }) do
      for _, short_first in ipairs({ true, false }) do
        for _, global in ipairs({ false, true }) do
          local baseline
          for _, route in ipairs({ "control", "attached", "detach", "before" }) do
            ui.exec("setup_keys(...)", timeout, short_first, global, route)
            if route == "before" then
              ui.exec("sub:detach()")
            end
            ui.input("i")
            vim.wait(55)
            if route == "detach" then
              ui.exec("sub:detach()")
            end
            ui.input("j")
            vim.wait(60)
            local blocked = ui.rpc("nvim_get_mode").blocking
            ui.input("k<Esc>")
            ui.eventually("native prefix finished", [[return {vim.fn.mode()=="n"}]])
            local actual = { blocked, ui.exec("return vim.fn.getline(1)") }
            baseline = baseline or actual
            expect(baseline, actual, "host prefix priority " .. route)
            if route == "attached" then
              ui.exec("vim.api.nvim_set_current_win(pane)")
              ui.input("ijl<Esc>")
              ui.eventually("subscriber still dispatches", "return {hits==1,hits}")
              ui.exec("vim.api.nvim_set_current_win(host); sub:detach()")
            end
            ui.exec(
              [[
              local opts = {buffer=not ...}
              vim.keymap.del("i","j",opts)
              vim.keymap.del("i","jk",opts)
              vim.api.nvim_set_current_line("")
            ]],
              global
            )
          end
        end
      end
    end
  end)
end

function cases.cleanup_during_display_swap()
  for _, mode in ipairs({ "float", "split" }) do
    for _, layout in ipairs({ false, true }) do
      for _, redirect in ipairs({ false, true }) do
        local source = devon.log.new({ client = "source" })
        local b = source:bufnr()
        source:detach()
        local reader = layout
            and devon.layout.new({ mode = mode, client = "reader", panes = { { name = "data" } } })
          or devon.win.new(mode, { client = "reader" })
        assert(reader:open())
        local handle = layout and reader:pane("data") or reader
        local w, original = handle:winid(), handle:bufnr()
        local other = redirect and api.nvim_create_buf(false, true)
        local closed
        api.nvim_create_autocmd("BufWinEnter", {
          buffer = b,
          once = true,
          callback = function()
            devon.close_all({ client = "source" })
            closed = true
            if redirect then
              api.nvim_win_set_buf(w, other)
            end
          end,
        })
        local function bind(target)
          return handle:set_buf(target, { attachment = "owned_display" })
        end
        local result = bind(b)
        assert(closed and api.nvim_win_is_valid(w), mode .. " lost the reader")
        expect(not redirect, result, "only accepted swaps succeed")
        expect(other or b, api.nvim_win_get_buf(w), "preserve the chosen buffer")
        devon.close_all({ client = "source" })
        expect(not redirect, api.nvim_buf_is_valid(b), "release the rejected display")
        assert(bind(original))
        assert(not api.nvim_buf_is_valid(b))
        reader:destroy()
        if other then
          api.nvim_buf_delete(other, { force = true })
        end
      end
    end
  end
end

function cases.reentrant_display_handoff()
  local function display(client)
    local log = devon.log.new({ client = client })
    local b = log:bufnr()
    log:detach()
    return b
  end
  for _, layout in ipairs({ false, true }) do
    for _ = 1, 4 do
      local first, next_buf = display("first"), display("next")
      local owner = layout
          and devon.layout.new({
            client = "reader",
            panes = { { name = "data", bufnr = first } },
          })
        or devon.win.new("float", { client = "reader", bufnr = first })
      local handle = layout and owner:pane("data") or owner
      devon.close_all({ client = "first" })
      local nested
      api.nvim_create_autocmd("BufWipeout", {
        buffer = first,
        once = true,
        callback = function()
          nested = handle:set_buf(next_buf, { attachment = "owned_display" })
        end,
      })
      handle:set_buf(api.nvim_get_current_buf(), { attachment = "lent_display" })
      assert(nested and handle:bufnr() == next_buf)
      devon.close_all({ client = "next" })
      assert(api.nvim_buf_is_valid(next_buf), "reentrant display lost its holder")
      assert(owner:open())
      assert(api.nvim_win_get_buf(handle:winid()) == next_buf)
      owner:destroy()
      assert(not api.nvim_buf_is_valid(next_buf))
    end
  end
end

function cases.windows_hold_display_across_reopen()
  for _, mode in ipairs({ "float", "split" }) do
    for _, route in ipairs({ "open", "closed", "rebind", "rebind_closed", "layout" }) do
      local log = devon.log.new({ client = "source" })
      local b = log:bufnr()
      log:detach()
      local host = api.nvim_get_current_buf()
      local layout = route == "layout"
      local external = layout or route:match("^rebind")
      local reader = layout
          and devon.layout.new({
            client = "reader",
            mode = mode,
            panes = {
              { name = "data", bufnr = host },
            },
          })
        or devon.win.new(mode, { client = "reader", bufnr = external and host or b, enter = false })
      local handle = layout and reader:pane("data") or reader
      if route ~= "rebind_closed" and not layout then
        assert(reader:open())
      end
      if external then
        assert(handle:set_buf(b, { attachment = "owned_display" }))
      end
      if route == "closed" then
        reader:close()
      end
      devon.close_all({ client = "source" })
      assert(api.nvim_buf_is_valid(b), mode .. " " .. route)
      if not reader:is_open() then
        assert(reader:open())
      end
      assert(api.nvim_win_get_buf(handle:winid()) == b)
      if route == "rebind" then
        assert(handle:set_buf(host, { attachment = "lent_display" }))
        assert(not api.nvim_buf_is_valid(b))
        devon.close_all()
        assert(reader:is_open(), "lent-only reader is outside default cleanup")
      else
        devon.close_all()
        assert(not api.nvim_buf_is_valid(b), "default cleanup includes acquired display")
      end
      reader:destroy()
      assert(api.nvim_buf_is_valid(host))
    end
  end
end

function cases.actions_selection_remaps_alias()
  with_input(function(ui)
    for _, pair in ipairs({ { "<C-I>", "<Tab>" }, { "<C-J>", "<NL>" }, { "<C-M>", "<CR>" } }) do
      local control, alias = unpack(pair)
      for _, stage in ipairs({ "source", "id", "item", "primary", "stable", "independent" }) do
        ui.exec(
          [[
          local control,alias,stage=...
          local api=vim.api
          api.nvim_set_current_buf(api.nvim_create_buf(false,true))
          calls={}
          local function replacement() calls[#calls+1]="new" end
          local function record(name)
            calls[#calls+1]=name
            if name==stage or (stage=="primary" and name=="id") then
              local changed=stage=="primary" and control or alias
              vim.keymap.set("n",changed,replacement,{buffer=true})
              assert(vim.fn.maparg(changed,"n",false,true).callback==replacement)
            end
          end
          if stage=="independent" then vim.keymap.set("n",alias,replacement,{buffer=true}) end
          local widget={selection_source=function()
            record("source")
            return {
              id_at=function() record("id");return "a" end,
              item_at=function() record("item");return {id="a"} end
            }
          end}
          sub=require("devon").actions.attach(0,{{key=control,fn=function()record("action")end}},
            {winid=api.nvim_get_current_win(),widget=widget,help_key=false})
        ]],
          control,
          alias,
          stage
        )
        ui.input(stage == "independent" and control or alias)
        local order = { "source", "id", "item", "action" }
        local count = ({ source = 1, id = 2, item = 3, primary = 2 })[stage] or 4
        local expected = vim.list_slice(order, 1, count)
        expect(expected, ui.exec("return calls"), alias .. " " .. stage)
        if stage ~= "stable" then
          local changed = stage == "primary" and control or alias
          ui.input(changed)
          expected[#expected + 1] = "new"
          expect(expected, ui.exec("return calls"), "next key")
          ui.exec("sub:detach()")
          ui.input(changed)
          expected[#expected + 1] = "new"
          expect(expected, ui.exec("return calls"), "detach")
        else
          ui.exec("sub:detach()")
        end
      end
    end
  end)
end

function cases.actions_reentrant_selection()
  local host, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local function check(stage, change)
    vim.cmd.vsplit()
    local pane, sub = api.nvim_get_current_win(), nil
    local calls = {}
    local function record(name)
      calls[#calls + 1] = name
      if name ~= stage then
        return
      end
      if change == "close" then
        api.nvim_win_close(pane, true)
      elseif change == "redirect" then
        api.nvim_set_current_win(host)
      elseif change == "buffer" then
        api.nvim_win_set_buf(pane, api.nvim_create_buf(false, true))
      elseif change == "remap" then
        vim.keymap.set("n", "zI", function()
          record("remapped")
        end, { buffer = bufnr })
      elseif change == "detach" or change == "replace" then
        sub:detach()
        if change == "replace" then
          sub = devon.actions.attach(bufnr, {
            {
              key = "zI",
              fn = function()
                record("replacement")
              end,
            },
          }, { winid = pane, help_key = false })
        end
      end
    end
    local widget = {
      selection_source = function()
        record("source")
        return {
          id_at = function()
            record("id")
            return "a"
          end,
          item_at = function()
            record("item")
            return { id = "a" }
          end,
        }
      end,
    }
    sub = devon.actions.attach(bufnr, {
      {
        key = "zI",
        fn = function()
          record("action")
        end,
      },
    }, { winid = pane, widget = widget, help_key = false })
    keys("zI")
    local order = { "source", "id", "item", "action" }
    expect(vim.list_slice(order, 1, vim.fn.index(order, stage) + 1), calls, stage .. " " .. change)
    sub:detach()
    if change == "remap" then
      vim.keymap.del("n", "zI", { buffer = bufnr })
    end
    if api.nvim_win_is_valid(pane) then
      api.nvim_win_close(pane, true)
    end
  end
  check("action", "stable")
  for _, stage in ipairs({ "id", "source", "item" }) do
    for _, change in ipairs({ "close", "redirect", "buffer", "detach", "replace", "remap" }) do
      check(stage, change)
    end
  end
end

local function host_redirect(events, exercise_complete_input)
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      local root=vim.fn.getcwd()
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      vim.o.timeout=false
      local listeners=vim.on_key()
      function prepare(mode, binding, event, route)
        local reverse = route=="out" or route=="out_full"
        local starts_in_pane = reverse or route=="pane"
        local stays = route=="stay" or route=="rebind" or route=="pane"
        local destination = (reverse or not starts_in_pane and stays) and host or pane
        api.nvim_set_current_win(starts_in_pane and pane or host)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(0,{1,0})
        local side
        if event:sub(1,3)=="Buf" and event~="BufNew" and event~="BufFilePost"
          and event~="BufWritePost" and event~="BufReadPost" then
          side=api.nvim_create_buf(true,false)
        end
        local created, fired, resolved
        hits,read = 0,""
        local sub=require("devon").actions.attach(0, {{mode=binding,key="jk",
          fn=function() hits=hits+1 end}}, {winid=pane,help_key=false})
        if route=="detach" then sub:detach() end
        if route=="rebind" then vim.keymap.set(mode,"j","OLD",{buffer=true}) end
        vim.keymap.set(mode,"<F4>",function()
          if route=="rebind" and vim.fn.maparg("j",mode)=="OLD" then
            vim.keymap.set(mode,"j","NEW",{buffer=true})
          end
          if side then api.nvim_buf_delete(side,{force=true})
          elseif event=="CmdUndefined" then
            vim.cmd.HostResolve()
            assert(resolved==1 and api.nvim_get_current_win()==destination)
          elseif event=="BufWritePost" or event=="BufReadPost" then
            api.nvim_exec_autocmds(event,{buffer=0,modeline=false})
          elseif event=="BufFilePost" then vim.cmd("silent file devon-example-"..vim.uv.hrtime())
          elseif event=="BufNew" then created=api.nvim_create_buf(false,true)
          elseif event=="QuickFixCmdPost" then vim.cmd("cgetexpr []")
          elseif event=="ModeChanged" then
            vim.cmd(route=="read" and "normal! vxv" or "normal! vv")
            assert(fired)
          elseif event=="RecordingEnter" or event=="RecordingLeave" then
            -- getcharstr() reads :normal's typeahead before the outer input.
            local keys=event=="RecordingEnter" and "qaxq" or "qaqx"
            vim.cmd("normal! "..(route=="read" and keys or "qaq"))
            local landed = reverse or route=="stay" or route=="rebind"
            assert(fired and api.nvim_get_current_win()==(landed and host or pane))
          elseif event=="DiagnosticChanged" then vim.diagnostic.set(api.nvim_create_namespace("redirect"),0,{})
          elseif event=="DirChanged" then vim.cmd("lcd ..")
          elseif event=="ColorScheme" then vim.cmd("colorscheme default")
          else api.nvim_exec_autocmds(event,{}) end
        end,{buffer=true})
        local trigger = event=="ModeChanged" and {pattern="*:v"} or {buffer=side}
        if event=="CmdUndefined" then trigger.pattern="HostResolve" end
        trigger.once=true
        trigger.callback=function()
          fired=true
          if route=="read" then read=vim.fn.getcharstr() end
          if event=="CmdUndefined" then
            api.nvim_create_user_command("HostResolve",function() resolved=(resolved or 0)+1 end,{})
          end
          if not stays then api.nvim_set_current_win(destination) end
        end
        function arm_redirect()
          -- Native command-line input can expand a mapped j before reporting
          -- the preceding a. Rebind before the burst in this control.
          if event=="CmdlineChanged" and route=="rebind" then
            vim.keymap.set(mode,"j","NEW",{buffer=true})
          end
          api.nvim_create_autocmd(event,trigger)
        end
        if event~="CmdlineChanged" then arm_redirect() end
        function finish()
          assert(fired and api.nvim_get_current_win()==destination)
          sub:detach()
          if created then api.nvim_buf_delete(created,{force=true}) end
          if event=="CmdUndefined" then
            assert(resolved==1)
            api.nvim_del_user_command("HostResolve")
          end
          assert(vim.on_key()==listeners)
          if route=="rebind" then vim.keymap.del(mode,"j",{buffer=true}) end
          vim.keymap.del(mode,"<F4>",{buffer=true})
          if event=="DirChanged" then
            api.nvim_win_call(reverse and pane or host,function() vim.cmd.lcd(vim.fn.fnameescape(root)) end)
          end
        end
      end
    ]])
    local changed = events[1] == "CmdlineChanged"
    local routes = { "in", "out", "read", "stay", "detach", "rebind" }
    if exercise_complete_input then
      vim.list_extend(routes, { "pane", "out_full" })
    end
    for _, mode in ipairs(changed and { "c" } or { "i", "c" }) do
      for _, event in ipairs(events) do
        for _, route in ipairs(routes) do
          ui.exec("prepare(...)", mode, route == "read" and mode or "!", event, route)
          ui.input(mode == "i" and "i" or ":")
          ui.eventually("stable input", [[return {vim.fn.mode()==...}]], mode)
          vim.wait(30)
          local hit = route == "in" or route == "read" or route == "pane"
          local raw = route == "read" and event ~= "ModeChanged" and not event:match("^Recording")
          if changed then
            ui.exec("arm_redirect()")
          end
          local input = (hit or route == "out_full") and "jk" or "j"
          ui.input((changed and "a" or "<F4>") .. (raw and "x" or "") .. input)
          vim.wait(changed and 90 or 45)
          local blocked = ui.rpc("nvim_get_mode").blocking
          if blocked then
            ui.input("<Esc>")
          end
          expect(false, blocked, mode .. " " .. event .. " " .. route)
          local typed = hit and "" or route == "rebind" and "NEW" or input
          expect(
            {
              hit and 1 or 0,
              mode == "i" and typed .. "a" or "a",
              mode == "c" and (changed and "a" or "") .. typed or "",
              route == "read" and "x" or "",
            },
            ui.exec("return {hits,vim.fn.getline(1),vim.fn.getcmdline(),read}"),
            mode .. " " .. event .. " " .. route
          )
          ui.input("<Esc>")
          ui.eventually("normal", [[return {vim.fn.mode()=="n"}]])
          ui.exec("finish()")
        end
      end
    end
  end)
end

function cases.actions_host_redirect()
  host_redirect({ "ColorScheme", "VimResized", "WinResized", "DirChanged" })
  host_redirect({ "CmdlineChanged" })
end

function cases.actions_lazy_command_redirect()
  host_redirect({ "CmdUndefined" }, true)
end

function cases.actions_replayed_write_redirect()
  host_redirect({ "BufWritePost", "BufReadPost", "FocusLost", "VimResume" }, true)
end

local function native_prefix_redirect(triggers, expr, suffix)
  with_input(function(ui)
    ui.exec([[
      local api, fn = vim.api, vim.fn
      vim.o.timeout = false
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      local listeners = vim.on_key()
      function prepare_native(mode, trigger, native, from_pane, to_pane, expr, suffix)
        local target = to_pane and pane or host
        api.nvim_set_current_win(from_pane and pane or host)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(0,{1,0})
        vim.v.errmsg = ""
        local calls, loads = {}, 0
        if suffix then
          local count = 0
          vim.keymap.set(mode,suffix=="consumed" and "k" or "x",function()
            count=count+1
            calls[#calls+1]="expr"..count
            if suffix=="read" then
              calls[#calls+1]="read"..fn.getchar(0)
              return "T"
            end
            return tostring(count)
          end,{buffer=true,expr=true})
        end
        local function original() calls[#calls+1] = "host" return "" end
        if native then vim.keymap.set(mode,native,original,{buffer=true,nowait=true,expr=expr}) end
        local sub = require("devon").actions.attach(0,{{mode="!",key="jk",fn=function(ctx)
          assert(ctx.winid==pane)
          calls[#calls+1] = "pane"
        end}}, {winid=pane,help_key=false})
        if trigger~="direct" and trigger~="silent" then
          api.nvim_create_autocmd(trigger,{
            once=true,pattern=trigger=="CmdUndefined" and "HostResolve" or nil,callback=function()
              if trigger=="CmdUndefined" then
                api.nvim_create_user_command("HostResolve",function() loads=loads+1 end,{})
              end
              api.nvim_set_current_win(target)
            end,
          })
        end
        vim.keymap.set(mode,"<F4>",function()
          if trigger=="CmdUndefined" then vim.cmd.HostResolve()
          elseif trigger=="direct" then api.nvim_set_current_win(target)
          elseif trigger=="silent" then
            if api.nvim_get_current_win()~=target then vim.cmd("noautocmd wincmd w") end
          else api.nvim_exec_autocmds(trigger,{}) end
        end,{buffer=true})
        function native_result()
          return {calls,fn.getline(1),fn.getcmdline(),api.nvim_get_current_win()==target,loads,vim.v.errmsg}
        end
        function finish_native()
          sub:detach()
          if native then
            assert(fn.maparg(native,mode,false,true).callback==original)
            vim.keymap.del(mode,native,{buffer=true})
          end
          if suffix then vim.keymap.del(mode,suffix=="consumed" and "k" or "x",{buffer=true}) end
          if trigger=="CmdUndefined" then api.nvim_del_user_command("HostResolve") end
          vim.keymap.del(mode,"<F4>",{buffer=true})
          assert(vim.on_key()==listeners)
        end
      end
    ]])
    local failures = {}
    for _, mode in ipairs({ "i", "c" }) do
      for _, trigger in ipairs(triggers) do
        local native_keys = suffix == "consumed" and { "j" }
          or suffix and { "j", "jk" }
          or { false, "j", "jk" }
        for _, native in ipairs(native_keys) do
          for _, from_pane in ipairs(suffix and { false } or { true, false }) do
            for _, to_pane in ipairs(suffix and { true } or { true, false }) do
              ui.exec(
                "prepare_native(...)",
                mode,
                trigger,
                native,
                from_pane,
                to_pane,
                expr == true,
                suffix
              )
              ui.input(mode == "i" and "i" or ":")
              ui.eventually(
                "stable input with native mapping",
                [[return {vim.fn.mode()==...}]],
                mode
              )
              vim.wait(25)
              ui.input((suffix == "read" or suffix == "count") and "<F4>jkx" or "<F4>jk")
              if suffix == "read" then
                vim.wait(300)
              end
              local actual = ui.exec("return native_result()")
              local typed = to_pane and "" or native == "j" and "k" or not native and "jk" or ""
              local expected = {
                to_pane and { "pane" } or native and { "host" } or {},
                (mode == "i" and typed or "") .. "a",
                mode == "c" and typed or "",
                true,
                trigger == "CmdUndefined" and 1 or 0,
                "",
              }
              if suffix == "count" or suffix == "read" then
                local reading = suffix == "read"
                local text = reading and "T" or "1"
                expected[1] = reading and { "pane", "expr1", "read0" } or { "pane", "expr1" }
                expected[2] = mode == "i" and text .. "a" or "a"
                expected[3] = mode == "c" and text or ""
              end
              if not vim.deep_equal(expected, actual) then
                local label = vim.inspect({ mode, trigger, native, from_pane, to_pane, suffix })
                failures[#failures + 1] = ("%s expected %s, got %s"):format(
                  label,
                  vim.inspect(expected),
                  vim.inspect(actual)
                )
              end
              if suffix == "read" then
                ui.input("z<Esc>")
                vim.wait(60)
                expect(
                  { "n", mode == "i" and "Tza" or "a" },
                  ui.exec("return {vim.fn.mode(),vim.fn.getline(1)}"),
                  "next batch after reading expression"
                )
              else
                ui.input("<Esc>")
              end
              ui.eventually("closed input with native mapping", [[return {vim.fn.mode()=="n"}]])
              ui.exec("finish_native()")
            end
          end
        end
      end
    end
    assert(#failures == 0, table.concat(failures, "\n"))
  end)
end

function cases.actions_native_prefix_redirect()
  native_prefix_redirect({ "CmdUndefined", "FocusLost", "direct" })
end

function cases.actions_native_prefix_events()
  native_prefix_redirect({ "BufReadPost", "VimResume", "BufWritePost" })
end

function cases.actions_native_prefix_silent_redirect()
  native_prefix_redirect({ "BufWritePre", "silent" })
  native_prefix_redirect({ "BufWritePre", "silent" }, true)
end

function cases.actions_native_prefix_expression_suffix()
  native_prefix_redirect({ "direct", "BufWritePre", "silent" }, false, "count")
end

function cases.actions_native_prefix_expression_consumed()
  native_prefix_redirect({ "direct", "BufWritePre", "silent" }, false, "consumed")
end

function cases.actions_native_prefix_expression_read()
  native_prefix_redirect({ "direct", "BufWritePre", "silent" }, false, "read")
end

function cases.actions_native_prefix_conditional_rebind()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      vim.o.timeout = false
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      function prepare(mode, key, literal, immediate, expr, attached)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(host,{1,0})
        local calls = {}
        local original = literal and (expr and '"OLD"' or "OLD") or function()
          calls[#calls+1]="old"
          return "A"
        end
        local function fresh() calls[#calls+1]="new" end
        local opts = {buffer=true,nowait=immediate}
        vim.keymap.set(mode,key,original,{buffer=true,nowait=immediate,expr=expr})
        local sub = attached and require("devon").actions.attach(0,{
          {mode="!",key="jk",fn=function() calls[#calls+1]="pane" end},
        },{winid=pane,help_key=false})
        vim.keymap.set(mode,"<F4>",function()
          local map = vim.fn.maparg(key,mode,false,true)
          if (map.callback or map.rhs)==original then vim.keymap.set(mode,key,fresh,opts) end
        end,{buffer=true})
        function result() return {calls,vim.fn.getline(1),vim.fn.getcmdline()} end
        function cleanup()
          if sub then sub:detach() end
          local retained=vim.fn.maparg(key,mode,false,true).callback==fresh
          vim.keymap.del(mode,key,{buffer=true})
          vim.keymap.del(mode,"<F4>",{buffer=true})
          return retained
        end
      end
    ]])
    local failures = {}
    local function check(mode, key, literal, immediate, expr, attached)
      ui.exec("prepare(...)", mode, key, literal, immediate, expr, attached)
      ui.input(mode == "i" and "i" or ":")
      ui.eventually("stable input", [[return {vim.fn.mode()==...}]], mode)
      vim.wait(25)
      ui.input("<F4>jk")
      local actual = ui.exec("return result()")
      ui.input("<Esc>")
      ui.eventually("leave input", [[return {vim.fn.mode()=="n"}]])
      local retained = ui.exec("return cleanup()")
      local rest = key == "j" and "k" or ""
      local expected =
        { { "new" }, (mode == "i" and rest or "") .. "a", mode == "c" and rest or "" }
      if not retained or not vim.deep_equal(expected, actual) then
        failures[#failures + 1] = ("%s expected %s, got %s, retained %s"):format(
          vim.inspect({ mode, key, literal, immediate, expr, attached }),
          vim.inspect(expected),
          vim.inspect(actual),
          tostring(retained)
        )
      end
    end
    for _, mode in ipairs({ "i", "c" }) do
      for _, key in ipairs({ "j", "jk" }) do
        for _, literal in ipairs({ false, true }) do
          for _, immediate in ipairs({ true, false }) do
            check(mode, key, literal, immediate, false, true)
            check(mode, key, literal, immediate, true, false)
            check(mode, key, literal, immediate, true, true)
          end
        end
      end
    end
    assert(#failures == 0, table.concat(failures, "\n"))
  end)
end

function cases.actions_native_prefix_arguments()
  with_input(function(ui)
    ui.exec([[
      local api, fn = vim.api, vim.fn
      local host=api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane=api.nvim_get_current_win()
      vim.o.timeout=false
      function prepare(mode,prefix,route)
        api.nvim_set_current_win(host)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(host,{1,0})
        vim.v.errmsg = ""
        local seen = {}
        local function note(v) seen[#seen+1]=v end
        vim.keymap.set(mode,prefix,function() note("host") return "H" end,
          {buffer=true,expr=true,nowait=true})
        local sub = require("devon").actions.attach(0,{
          { mode="!", key=prefix.."k", fn=function() note("pane") end },
        },{winid=pane,help_key=false})
        local function redirect()
          if route=="off" then return sub:detach() end
          if route=="type" then return end
          note(fn.getchar(1))
          note(fn.getchar(0))
          if route=="argument" then vim.cmd("noautocmd wincmd w") end
        end
        vim.keymap.set(mode,"<F4>",route=="cmd" and "<Cmd>noautocmd wincmd w<CR>" or redirect,
          {buffer=true})
        function result()
          return {seen,fn.getline(1),fn.getcmdline(),vim.v.errmsg}
        end
        function finish()
          sub:detach()
          vim.keymap.del(mode,"<F4>",{buffer=true})
          vim.keymap.del(mode,prefix,{buffer=true})
        end
      end
    ]])
    for _, mode in ipairs({ "i", "c" }) do
      local function check(prefix, route, keys, expected, text)
        ui.exec("prepare(...)", mode, prefix, route)
        local start = mode == "i" and "i" or ":"
        ui.input("qa" .. start)
        ui.eventually("stable input", [[return {vim.fn.mode()==...}]], mode)
        vim.wait(25)
        ui.input("<F4>" .. keys)
        expect(
          { expected, (mode == "i" and text or "") .. "a", mode == "c" and text or "", "" },
          ui.exec("return result()"),
          mode .. " " .. route .. " " .. prefix
        )
        ui.input("<Esc>q")
        ui.eventually("leave input", [[return {vim.fn.mode()=="n" and vim.fn.reg_recording()==""}]])
        expect(
          start .. "<F4>" .. keys .. "<Esc>",
          ui.exec([[return vim.fn.keytrans(vim.fn.getreg("a"))]]),
          "record each physical key once"
        )
        ui.exec("finish()")
      end
      check("j", "read", "x", { 120, 120 }, "")
      check("j", "read", "j", { 106, 106 }, "")
      check("j", "argument", "xjk", { 120, 120, "pane" }, "")
      check("j", "off", "jk", { "host" }, "Hk")
      check("j", "off", "xjk", { "host" }, "xHk")
      check("j", "type", "xjk", { "host" }, "xHk")
      for _, prefix in ipairs({ "𐀀", "<F6>" }) do
        check(prefix, "cmd", prefix .. "k", { "pane" }, "")
      end
    end
  end)
end

function cases.actions_native_prefix_pending_keys()
  with_input(function(ui)
    ui.exec([[
      local api, fn = vim.api, vim.fn
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      function prepare(mode, key, opts)
        api.nvim_set_current_win(host)
        api.nvim_set_current_line("a")
        api.nvim_win_set_cursor(host,{1,0})
        vim.v.errmsg, vim.g.label = "", ""
        local calls = {}
        local function original() calls[#calls+1]="host" return "H" end
        vim.keymap.set(mode,key,original,{buffer=true,nowait=true,expr=not opts.label})
        local sub = not opts.bare and require("devon").actions.attach(0,{
          {mode="!",key="jk",fn=function(ctx)
            assert(ctx.winid==pane)
            calls[#calls+1]="pane"
          end},
        },{winid=pane,help_key=false})
        local function prepend()
          if opts.feed then api.nvim_feedkeys(opts.text or "x",opts.feed,false) end
        end
        local command = opts.label and ("<Cmd>let g:label='"..opts.label.."' | noautocmd wincmd w<CR>")
        vim.keymap.set(mode,"<F4>",command or prepend,{buffer=true})
        function result()
          return {calls,fn.getline(1),fn.getcmdline(),api.nvim_get_current_win()==(command and pane or host),
            vim.g.label,vim.v.errmsg}
        end
        function finish()
          if sub then sub:detach() end
          assert(fn.maparg(key,mode,false,true).callback==original)
          vim.keymap.del(mode,key,{buffer=true})
          vim.keymap.del(mode,"<F4>",{buffer=true})
        end
      end
    ]])
    local failures = {}
    for _, mode in ipairs({ "i", "c" }) do
      local function check(key, opts)
        ui.exec("prepare(...)", mode, key, opts)
        ui.input(mode == "i" and "i" or ":")
        ui.eventually("stable input", [[return {vim.fn.mode()==...}]], mode)
        vim.wait(25)
        ui.input("<F4>" .. (opts.keys or "jk"))
        local actual = ui.exec("return result()")
        local prepended = opts.text or (opts.feed and "x" or "")
        local text = opts.label and "" or prepended .. (key == "j" and "Hk" or "H")
        local expected = {
          { opts.label and "pane" or "host" },
          (mode == "i" and text or "") .. "a",
          mode == "c" and text or "",
          true,
          opts.label or "",
          "",
        }
        if not vim.deep_equal(expected, actual) then
          failures[#failures + 1] = ("%s expected %s, got %s"):format(
            vim.inspect({ mode, key, opts }),
            vim.inspect(expected),
            vim.inspect(actual)
          )
        end
        ui.input("<Esc>")
        ui.eventually("leave input", [[return {vim.fn.mode()=="n"}]])
        ui.exec("finish()")
      end
      for _, key in ipairs({ "j", "jk" }) do
        for _, feed in ipairs({ false, "in", "im" }) do
          check(key, { feed = feed, bare = true })
          check(key, { feed = feed })
        end
      end
      check("jk", { feed = "im", text = "xyz" })
      check("jk", { feed = "in", text = "j" })
      check("jk", { feed = "im", text = "j" })
      check("j", { feed = "in", text = "j" })
      check("jk", { keys = "jjk", text = "j" })
      check("j", { label = "test" })
      check("j", { label = "中文" })
      check("j", { label = "一𐀀" }) -- UTF-8 continuation bytes include K_SPECIAL.
    end
    assert(#failures == 0, table.concat(failures, "\n"))
  end)
end

function cases.actions_command_line_batch()
  with_input(function(ui)
    ui.exec([[
      local api, fn = vim.api, vim.fn
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      vim.o.timeout = false
      local key_count = vim.on_key()
      local shared = api.nvim_get_current_buf()
      local foreign = api.nvim_create_buf(false,true)
      api.nvim_buf_set_lines(foreign,0,-1,false,{"b"})
      local other = api.nvim_open_win(foreign,false,{win=pane,split="right"})
      function prepare_batch(binding, from_pane, native)
        local start = from_pane and pane or host
        api.nvim_set_current_win(start)
        api.nvim_win_set_buf(start,shared)
        api.nvim_set_current_line("a")
        vim.v.errmsg = ""
        local calls, changes = {}, 0
        local function original() calls[#calls+1] = "host" end
        local function replacement() calls[#calls+1] = "replacement" end
        local native_keys = type(native)=="table" and native or native and {native} or {}
        for _, key in ipairs(native_keys) do
          vim.keymap.set("c",key,original,{buffer=true,nowait=true})
        end
        local opts = {winid=pane,help_key=false}
        local function attach(name)
          return require("devon").actions.attach(0,{{mode=binding,key="jk",
            fn=function(ctx)
              assert(ctx.winid==pane)
              calls[#calls+1] = name
            end}},opts)
        end
        local sub = binding and attach("pane")
        local target, changed_key
        function on_first_change(to_pane, change, expected)
          target = to_pane=="other" and other or to_pane=="buffer" and start or to_pane and pane or host
          if change=="none" then return end
          api.nvim_create_autocmd("CmdlineChanged",{once=true,callback=function()
            assert(fn.getcmdline()==(expected or "a"))
            changes = changes+1
            if target~=start then api.nvim_set_current_win(target) end
            if to_pane=="buffer" then api.nvim_win_set_buf(start,foreign) end
            if change=="rebind" then
              vim.keymap.set("c","jk",replacement,{buffer=true,nowait=true})
              changed_key = true
            elseif change then
              sub:detach()
              sub = change=="successor" and attach("successor")
            end
          end})
        end
        function batch_result()
          return {calls,fn.getcmdline(),fn.getline(1),changes,api.nvim_get_current_win()==target,vim.v.errmsg}
        end
        function finish_batch()
          if sub then sub:detach() end
          if api.nvim_win_get_buf(start)~=shared then api.nvim_win_set_buf(start,shared) end
          api.nvim_buf_call(shared,function()
            if changed_key then
              assert(fn.maparg("jk","c",false,true).callback==replacement)
              vim.keymap.del("c","jk",{buffer=true})
            end
            local order = {}
            for _, map in ipairs(api.nvim_buf_get_keymap(shared,"c")) do
              if map.callback==original then order[#order+1] = map.lhs end
            end
            assert(vim.deep_equal(vim.fn.reverse(order),native_keys))
            for _, key in ipairs(native_keys) do
              assert(fn.maparg(key,"c",false,true).callback==original)
              vim.keymap.del("c",key,{buffer=true})
            end
          end)
          assert(vim.on_key()==key_count)
        end
      end
    ]])
    local function run(binding, from_pane, to_pane, native, split, change, keys, next_keys)
      ui.exec("prepare_batch(...)", binding, from_pane, native)
      ui.input(":")
      ui.eventually("command line entered", [[return {vim.fn.mode()=="c"}]])
      vim.wait(40)
      ui.exec("on_first_change(...)", to_pane, change)
      if split then
        ui.input("a")
        ui.eventually("first change applied", [[return {vim.fn.getcmdline()=="a"}]])
        ui.input(keys or "jk")
      else
        ui.input("a" .. (keys or "jk"))
      end
      vim.wait(15)
      local result = ui.exec("return batch_result()")
      if next_keys then
        ui.input(next_keys)
        ui.eventually("successor receives its next key", [[return {#batch_result()[1]==1}]])
        expect({ "successor" }, ui.exec("return batch_result()[1]"), "subsequent input")
      end
      ui.input("<Esc>")
      ui.eventually("command line closed", [[return {vim.fn.mode()=="n"}]])
      ui.exec("finish_batch()")
      return result
    end
    local failures = {}
    local function check(expected, actual, label)
      if not vim.deep_equal(expected, actual) then
        failures[#failures + 1] = ("%s expected %s, got %s"):format(
          label,
          vim.inspect(expected),
          vim.inspect(actual)
        )
      end
    end
    for _, from_pane in ipairs({ true, false }) do
      for _, to_pane in ipairs({ true, false }) do
        for _, native in ipairs({ false, "j", "jk" }) do
          local command = native == "j" and "ak" or native == "jk" and "a" or "ajk"
          local expected_host = { native and { "host" } or {}, command, "a", 1, true, "" }
          for _, split in ipairs({ false, true }) do
            if not to_pane then
              check(expected_host, run(false, from_pane, to_pane, native, split), "native control")
            end
            for _, binding in ipairs({ "!", "c" }) do
              local expected = to_pane and { { "pane" }, "a", "a", 1, true, "" } or expected_host
              local label = vim.inspect({ binding, from_pane, to_pane, native, split })
              check(expected, run(binding, from_pane, to_pane, native, split), label)
            end
          end
        end
      end
    end
    -- An earlier input must not be delivered to a replacement subscription.
    check(
      { {}, "a", "a", 1, true, "" },
      run("c", true, true, false, false, "successor", nil, "jk"),
      "successor"
    )
    check({ {}, "ajk", "a", 1, true, "" }, run("c", true, true, false, false, "detach"), "detach")
    check(
      { { "replacement" }, "a", "a", 1, true, "" },
      run("c", true, true, false, false, "rebind"),
      "rebind"
    )
    check(
      { { "pane", "pane" }, "a", "a", 1, true, "" },
      run("!", false, true, false, false, nil, "jkjk"),
      "redirect into two mapped prefixes"
    )
    check(
      { { "host", "host" }, "a", "a", 1, true, "" },
      run("c", true, false, "jk", false, nil, "jkjk"),
      "redirect into two native Lua mappings"
    )
    check(
      { { "pane" }, "a", "a", 0, true, "" },
      run("c", true, true, false, false, "none"),
      "no change autocmd"
    )
    for _, native in ipairs({ { "jk", "j" }, { "j", "jk" } }) do
      check(
        { { "pane" }, "a", "a", 1, true, "" },
        run("c", false, true, native, false),
        "two native prefixes when entering the pane"
      )
      check(
        { { "host" }, "a", "a", 1, true, "" },
        run("c", true, false, native, false),
        "two native prefixes when leaving the pane"
      )
    end
    for _, edit in ipairs({ "<BS>", "<Del>" }) do
      for _, target in ipairs({ true, false, "other", "buffer" }) do
        for _, native in ipairs({ false, "jk" }) do
          ui.exec("prepare_batch('c',...)", target ~= true, native)
          ui.input(":z")
          ui.eventually("command line has text to remove", [[return {vim.fn.getcmdline()=="z"}]])
          if edit == "<Del>" then
            ui.input("<Left>")
            ui.eventually("at start of command line", [[return {vim.fn.getcmdpos()==1}]])
          end
          vim.wait(35)
          ui.exec("on_first_change(...)", target, false, "")
          ui.input(edit .. "jk")
          local foreign = type(target) == "string"
          local host = not foreign and native and target == false
          local expected = {
            target == true and { "pane" } or host and { "host" } or {},
            (target == true or host) and "" or "jk",
            foreign and "b" or "a",
            1,
            true,
            "",
          }
          check(expected, ui.exec("return batch_result()"), vim.inspect({ edit, target, native }))
          ui.input("<Esc>")
          ui.eventually("command line closed after edit", [[return {vim.fn.mode()=="n"}]])
          ui.exec("finish_batch()")
        end
      end
    end
    assert(#failures == 0, table.concat(failures, "\n"))
  end)
end

function cases.actions_repeated_input_redirect()
  with_input(function(ui)
    for _, mode in ipairs({ "i", "c" }) do
      ui.exec(
        [[
        local api, fn, mode = vim.api, vim.fn, ...
        vim.o.timeout = false
        api.nvim_set_current_buf(api.nvim_create_buf(false,true))
        api.nvim_set_current_line("a")
        local host = api.nvim_get_current_win()
        vim.cmd.vsplit()
        local pane = api.nvim_get_current_win()
        api.nvim_set_current_win(host)
        local before = vim.on_key()
        local hit, read, moves = {}, {}, 0
        local autocmd = api.nvim_create_autocmd("CursorHoldI",{callback=function()
          read[#read+1] = fn.getcharstr()
          moves = moves+1
          api.nvim_set_current_win(moves==2 and host or pane)
        end})
        vim.keymap.set(mode,"<F4>",function()
          api.nvim_exec_autocmds("CursorHoldI",{buffer=0,modeline=false})
        end,{buffer=true})
        local attach = require("devon").actions.attach
        local opts = {winid=pane,help_key=false}
        local sub
        local function install(name)
          sub = attach(0,{{mode="!",key="jk",fn=function(ctx)
            assert(ctx.winid==pane)
            hit[#hit+1]=name
            if name=="first" then
              sub:detach()
              install("successor")
            end
          end}},opts)
        end
        install("first")
        function inspect_repeated()
          return {hit,read,moves,fn.getline(1),fn.getcmdline(),api.nvim_get_current_win()==pane}
        end
        function detach_repeated()
          sub:detach()
          assert(before==vim.on_key())
          assert(fn.maparg("j",mode)=="" and fn.maparg("jk",mode)=="")
          api.nvim_del_autocmd(autocmd)
          api.nvim_set_current_win(host)
          api.nvim_win_close(pane,true)
        end
      ]],
        mode
      )
      ui.input(mode == "i" and "i" or ":")
      ui.eventually("input ready for repeated redirects", [[return {vim.fn.mode()==...}]], mode)
      -- Each handler reads a literal j before the editor receives the
      -- next prefix. The action also replaces itself before the next key.
      ui.input("<F4>jjk<F4>jj<F4>jjkjk")
      vim.wait(45)
      expect(false, ui.rpc("nvim_get_mode").blocking, "final prefix is resolved")
      expect({
        { "first", "successor", "successor" },
        { "j", "j", "j" },
        3,
        mode == "i" and "ja" or "a",
        mode == "c" and "j" or "",
        true,
      }, ui.exec("return inspect_repeated()"), mode .. " repeated prefix and redirect")
      ui.exec("detach_repeated()")
      ui.input("jk")
      ui.eventually(
        "native input after detaching in input mode",
        [[
        local current=vim.fn.getcmdline()
        local line=vim.fn.getline(1)
        return { (...=="i" and line=="jjka") or (...=="c" and current=="jjk"), {line,current} }
        ]],
        mode
      )
      ui.input("<Esc>")
      ui.eventually("left repeated input", [[return {vim.fn.mode()=="n"}]])
    end
  end)
end

function cases.actions_buffer_redirect()
  host_redirect({ "BufNew", "BufDelete", "BufWipeout", "BufUnload" })
end

function cases.actions_diagnostic_redirect()
  host_redirect({ "QuickFixCmdPost", "DiagnosticChanged" })
end

function cases.actions_recording_redirect()
  host_redirect({ "RecordingEnter", "RecordingLeave", "WinScrolled", "User" })
end

function cases.actions_temporary_mode_redirect()
  host_redirect({ "ModeChanged", "FocusGained", "FocusLost", "BufFilePost" })
end

function cases.actions_paired_prefix_order()
  for _, mode in ipairs({ "n", "i", "c" }) do
    local combined = mode == "n" and "" or "!"
    for _, scope in ipairs({ mode, combined }) do
      for _, key in ipairs({ "j<Tab>", "j<C-i>" }) do
        for _, reverse in ipairs({ true, false }) do
          local function long() end
          local function bind(lhs, callback)
            vim.keymap.set(scope, lhs, callback, { buffer = true, nowait = callback ~= long })
          end
          if reverse then
            bind("j<C-i>", long)
          end
          bind("j", function() end)
          if not reverse then
            bind("j<C-i>", long)
          end
          local function order()
            local out = {}
            for _, map in ipairs(api.nvim_buf_get_keymap(0, mode)) do
              if map.lhsraw:sub(1, 1) == "j" then
                out[#out + 1] = map.lhsraw
              end
            end
            return out
          end
          local before = order()
          local sub = devon.actions.attach(
            0,
            { { key = key, mode = mode, fn = error } },
            { help_key = false }
          )
          sub:detach()
          local label = scope .. " " .. mode .. " " .. key .. " " .. tostring(reverse)
          for _, alias in ipairs({ "j<Tab>", "j<C-i>" }) do
            assert(vim.fn.maparg(alias, mode, false, true).callback == long, label .. " " .. alias)
          end
          expect(before, order(), label)
          vim.keymap.del(scope, "j<C-i>", { buffer = true })
          vim.keymap.del(scope, "j", { buffer = true })
        end
      end
    end
  end
end

function cases.actions_three_mixed_prefixes()
  with_input(function(ui)
    local function read(attach)
      ui.exec(
        [[
        local api=vim.api
        vim.o.timeout=false
        api.nvim_set_current_buf(api.nvim_create_buf(false,true))
        hit=""
        local actions={}
        for i,k in ipairs({"j","jk","jkl"}) do
          vim.keymap.set(i==1 and "" or "n",k,function() hit=k end,{buffer=true,nowait=true})
          actions[i]={key=k,mode="n",fn=error}
        end
        if ... then require("devon").actions.attach(0,actions,{help_key=false}):detach() end
      ]],
        attach
      )
      ui.input("jk")
      vim.wait(25)
      local blocking = ui.rpc("nvim_get_mode").blocking
      ui.input("l")
      vim.wait(15)
      return { blocking, ui.exec("return hit") }
    end
    expect(read(false), read(true), "combined and single modes with overlapping prefixes")
  end)
end

-- Exercise both orders of each pair and compare against Neovim in the
-- same buffer. Remove the entire mode family between the two runs.
local function remap_matrix(mode, combined, recreate, immediate)
  local host, pane = shared_windows(api.nvim_get_current_buf())
  local function old() end
  local function replacement() end
  local function run(short, long, binding, scope, actions, native, changed, route)
    local options = { buffer = true, nowait = true }
    for _, key in ipairs(native) do
      options.nowait = key == "j"
      vim.keymap.set(key == "j" and short or long, key, old, options)
    end
    local first, second
    if route then
      local focus = route == "focus" or route == "repeat"
      local opts = { winid = focus and pane or nil, help_key = false }
      local a = { key = actions[1], mode = binding, fn = error, nowait = immediate }
      local b = { key = actions[2], mode = binding, fn = error, nowait = immediate }
      if route == "ordered" or route == "reverse" then
        first = devon.actions.attach(0, { a }, opts)
        second = devon.actions.attach(0, { b }, opts)
        if route == "reverse" then
          first, second = second, first
        end
      else
        first = devon.actions.attach(0, { a, b }, opts)
      end
      if route == "repeat" then
        api.nvim_set_current_win(pane)
        api.nvim_set_current_win(host)
      end
      if focus then
        api.nvim_set_current_win(pane)
      end
    end
    if recreate then
      vim.keymap.del(mode, changed, { buffer = true })
    end
    options.nowait = changed == "j"
    vim.keymap.set(scope, changed, replacement, options)
    if api.nvim_get_current_win() == pane then
      api.nvim_set_current_win(host)
    end
    if first then
      first:detach()
    end
    if second then
      second:detach()
    end
    local order = {}
    for _, map in ipairs(api.nvim_buf_get_keymap(0, mode)) do
      if map.lhs == "j" or map.lhs == "jk" then
        assert(map.callback == (map.lhs == changed and replacement or old))
        assert(map.nowait == (map.lhs == "j" and 1 or 0))
        order[#order + 1] = map.lhs
      end
    end
    assert(#order == 2)
    for _, key in ipairs(native) do
      vim.keymap.del(combined, key, { buffer = true })
    end
    return order
  end

  local modes, orders = { mode, combined }, { { "j", "jk" }, { "jk", "j" } }
  local dimensions = { modes, modes, modes, modes, orders, orders, orders[1] }
  local function compare(index, ...)
    if index > 0 then
      for _, value in ipairs(dimensions[index]) do
        compare(index - 1, value, ...)
      end
      return
    end
    local args = { ... }
    local expected = run(unpack(args))
    for _, route in ipairs({ "batch", "ordered", "reverse", "focus", "repeat" }) do
      args[8] = route
      local actual = run(unpack(args))
      if not vim.deep_equal(actual, expected) then
        expect(expected, actual, mode .. " " .. vim.inspect(args))
      end
    end
  end
  compare(#dimensions)
end

local function remap_input(mode, combined, prefix, recreate, variant)
  with_input(function(ui)
    for _, attached in ipairs({ false, true }) do
      ui.exec(
        [[
        local api,mode,combined,attached,recreate,variant=vim.api,...
        vim.o.timeout=false
        api.nvim_set_current_buf(api.nvim_create_buf(false,true))
        local host=api.nvim_get_current_win()
        vim.cmd.vsplit()
        local pane=api.nvim_get_current_win()
        api.nvim_set_current_win(host)
        hit=""
        local other=({n="x",i="c",c="i",o="n",s="x",x="s"})[mode]
        local untouched=function()hit="sibling" end
        local specs={}
        if variant=="extra" then specs[1]={key="jz",mode=combined,fn=error} end
        for _,key in ipairs({"j",variant=="tab" and "j<Tab>" or "jk"}) do
          vim.keymap.set(mode,key,function()hit=key end,{buffer=true,nowait=key=="j"})
          specs[#specs+1]={key=key,mode=combined,fn=error,nowait=variant=="immediate"}
        end
        vim.keymap.set(other,"jX",untouched,{buffer=true})
        local handle
        if attached then
          handle=require("devon").actions.attach(0,specs,{winid=pane,help_key=false})
        end
        api.nvim_set_current_win(pane)
        if recreate then vim.keymap.del(mode,"j",{buffer=true}) end
        vim.keymap.set(combined,"j",function()hit="new" end,{buffer=true,nowait=true})
        if handle then handle:detach() end
        assert(vim.fn.maparg("jX",other,false,true).callback==untouched)
        local first
        for _,map in ipairs(api.nvim_buf_get_keymap(0,other)) do
          if map.lhs=="j" or map.lhs=="jX" then first=map.lhs; break end
        end
        assert(first==(recreate and "j" or "jX"),variant.." "..tostring(recreate).." changed sibling priority: "..first)
        api.nvim_set_current_win(host)
        api.nvim_win_close(pane,true)
      ]],
        mode,
        combined,
        attached,
        recreate,
        variant
      )
      ui.input(prefix .. "j")
      vim.wait(40)
      local blocked = ui.rpc("nvim_get_mode").blocking
      ui.input(variant == "tab" and "<Tab>" or "k")
      vim.wait(35)
      expect(
        { not recreate, recreate and "new" or variant == "tab" and "j<Tab>" or "jk" },
        { blocked, ui.exec("return hit") },
        vim.inspect({ mode, attached, recreate, variant })
      )
      ui.input("<Esc>")
      ui.eventually("leave mode", [[return {vim.fn.mode()=="n"}]])
    end
  end)
end

for mode, prefix in pairs({ n = "", i = "i", c = ":", o = "d", x = "v", s = "gh" }) do
  cases["actions_combined_" .. mode] = function()
    local combined = (mode == "i" or mode == "c") and "!" or ""
    for _, recreate in ipairs({ false, true }) do
      for _, variant in ipairs({ "default", "immediate", "extra", "tab" }) do
        remap_input(mode, combined, prefix, recreate, variant)
      end
      for _, immediate in ipairs({ false, true }) do
        remap_matrix(mode, combined, recreate, immediate)
      end
    end
  end
end

local function sibling_prefix_restore(during_input)
  with_input(function(ui)
    local function run(route, change, short_rebind, immediate, input_mode, reverse_insert)
      ui.exec(
        [[
        local a,route,change,short_rebind,immediate,reverse_insert=vim.api,...
        vim.o.timeout=false
        a.nvim_set_current_buf(a.nvim_create_buf(false,true))
        local host=a.nvim_get_current_win()
        vim.cmd.vsplit()
        local pane=a.nvim_get_current_win()
        a.nvim_set_current_win(host)
        hit=""
        local function bind(mode,key)
          local name = mode..key
          vim.keymap.set(mode,key,function() hit=hit..name end,
            {buffer=true,desc=name,nowait=key~="jkl"})
        end
        if not reverse_insert then bind("i","jk") end
        bind("i","jkl")
        if reverse_insert then bind("i","jk") end
        if not short_rebind then bind("c","j") end
        bind("c","jk")
        if short_rebind then bind("c","j") end
        local opts={winid=pane,help_key=false}
        local short={mode="!",key="jk",fn=error,nowait=immediate}
        local long={mode="!",key="jkl",fn=error,nowait=immediate}
        local attach=require("devon").actions.attach
        local first,second
        if route=="reverse" or route=="ordered" then
          first=attach(0,{short},opts)
          second=attach(0,{long},opts)
          if route=="reverse" then first,second=second,first end
        elseif route~="native" then
          first=attach(0,{short,long},opts)
        end
        a.nvim_set_current_win(pane)
        function rebind()
          local key=short_rebind and "jk" or "jkl"
          if change=="rebuild" then vim.keymap.del("i",key,{buffer=true}) end
          if change~="none" then bind("!",key) end
        end
        function finish_rebind()
          if route=="switch" then a.nvim_set_current_win(host) end
          if first then first:detach() end
          if second then second:detach() end
          a.nvim_set_current_win(host)
          a.nvim_win_close(pane,true)
          local order={}
          for _,m in ipairs({"i","c"}) do
            for _,map in ipairs(a.nvim_buf_get_keymap(0,m)) do
              if map.lhs:sub(1,1)=="j" then table.insert(order,m..":"..map.desc) end
            end
          end
          return order
        end
      ]],
        route,
        change,
        short_rebind,
        immediate,
        reverse_insert
      )
      local read_mode = short_rebind and "i" or "c"
      local visit_mode = input_mode or (route == "visit" and read_mode)
      if visit_mode then
        ui.input(visit_mode == "i" and "i" or ":")
        ui.eventually("enter subscribed mode", [[return {vim.fn.mode()==...}]], visit_mode)
        vim.wait(25)
        if input_mode then
          ui.exec("rebind()")
        end
        ui.input("<Esc>")
        ui.eventually("leave subscribed mode", [[return {vim.fn.mode()=="n"}]])
      end
      if not input_mode then
        ui.exec("rebind()")
      end
      local order = ui.exec("return finish_rebind()")
      ui.input(read_mode == "i" and "i" or ":")
      ui.eventually("enter host mode", [[return {vim.fn.mode()==...}]], read_mode)
      local result = {}
      for _, key in ipairs({ "j", "k", "l" }) do
        ui.input(key)
        vim.wait(30)
        result[#result + 1] = ui.rpc("nvim_get_mode").blocking
      end
      local actual = ui.exec("return {hit,vim.fn.getcmdline(),vim.api.nvim_get_current_line()}")
      ui.input("<Esc>")
      ui.eventually("leave host mode", [[return {vim.fn.mode()=="n"}]])
      return { result, actual, order }
    end
    if during_input then
      local failures = {}
      for _, combination in ipairs({
        { "batch", "direct", true, "i", false },
        { "batch", "direct", false, "c", false },
        { "batch", "direct", true, "c", false },
        { "batch", "direct", false, "i", true },
        { "reverse", "rebuild", true, "i", false },
        { "ordered", "rebuild", false, "c", true },
        { "switch", "direct", true, "i", true },
        { "reverse", "none", true, "c", true },
      }) do
        local route, change, short, mode, reversed = unpack(combination)
        local native = run("native", change, short, true, mode, reversed)
        local actual = run(route, change, short, true, mode, reversed)
        if not vim.deep_equal(native, actual) then
          failures[#failures + 1] = ("%s expected %s, got %s"):format(
            vim.inspect(combination),
            vim.inspect(native),
            vim.inspect(actual)
          )
        end
      end
      assert(#failures == 0, table.concat(failures, "\n"))
      return
    end
    for _, change in ipairs({ "direct", "rebuild", "none" }) do
      for _, short_rebind in ipairs({ false, true }) do
        local native = run("native", change, short_rebind)
        expect(native, run("visit", change, short_rebind, true), "after input " .. change)
        for _, route in ipairs({ "batch", "ordered", "reverse", "switch" }) do
          expect(native, run(route, change, short_rebind), route .. " " .. change)
          expect(native, run(route, change, short_rebind, true), route .. " nowait " .. change)
        end
      end
    end
  end)
end

function cases.actions_sibling_prefix_restore()
  sibling_prefix_restore(false)
end

function cases.actions_sibling_prefix_restore_after_live_rebind()
  sibling_prefix_restore(true)
end

local function immediate_sibling_input(mode)
  with_input(function(ui)
    for _, shared in ipairs({ false, true }) do
      for _, short_first in ipairs({ true, false }) do
        ui.exec(
          [[
          local a,mode,shared,short_first=vim.api,...
          local sibling=mode=="i" and "c" or "i"
          vim.o.timeout=false
          a.nvim_set_current_buf(a.nvim_create_buf(false,true))
          if shared then vim.cmd.vsplit() end
          local function bind(mode,key)
            vim.keymap.set(mode,key,error,{buffer=true,nowait=key~="jkl"})
          end
          if short_first then bind(mode,"jk") end
          bind(mode,"jkl")
          if not short_first then bind(mode,"jk") end
          bind(sibling,"j")
          bind(sibling,"jk")
          hit=""
          sub=require("devon").actions.attach(0,{
            {mode="!",key="jk",nowait=true,fn=function() hit="jk" end},
            {mode="!",key="jkl",nowait=true,fn=function() hit="jkl" end},
          },{winid=a.nvim_get_current_win(),help_key=false})
        ]],
          mode,
          shared,
          short_first
        )
        ui.input(mode == "i" and "i" or ":")
        ui.eventually("enter input", [[return {vim.fn.mode()==...}]], mode)
        ui.input("jk")
        vim.wait(45)
        local waiting = ui.rpc("nvim_get_mode").blocking
        ui.input("l")
        ui.eventually("active key", [[return {hit~="",hit}]])
        expect(
          { short_first, short_first and "jkl" or "jk" },
          { waiting, ui.exec("return hit") },
          mode .. " active priority"
        )
        ui.input("<Esc>")
        ui.eventually("leave input", [[return {vim.fn.mode()=="n"}]])
        ui.exec("sub:detach(); if ... then vim.cmd.close() end", shared)
      end
    end
  end)
end

function cases.actions_immediate_sibling_input()
  immediate_sibling_input("i")
  immediate_sibling_input("c")
end

function cases.actions_shared_prefix_restore()
  with_input(function(ui)
    ui.exec([[
      local api=vim.api
      vim.o.timeout=false
      local host=api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane=api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      function prepare(mode,short_first,action_first,route,rebind)
        hit=""
        local function order(short) return short and {"j","jk"} or {"jk","j"} end
        local function map(k) hit=k end
        for _,k in ipairs(order(short_first)) do
          vim.keymap.set(mode,k,function()map(k)end,{buffer=true,nowait=k=="j"})
        end
        local specs={}
        for _,k in ipairs(order(action_first)) do
          specs[#specs+1]={mode="n",key=k,fn=error}
        end
        local function attach(items)
          return require("devon").actions.attach(0,items,{winid=pane,help_key=false})
        end
        local function replace()
          if rebind then
            local key,scope=rebind[1],rebind[2]
            if rebind[3] then vim.keymap.del(mode,key,{buffer=true}) end
            vim.keymap.set(scope,key,function()map("new")end,{buffer=true,nowait=key=="j"})
          end
        end
        if route~="native" then
          local separate=route=="reverse" or route=="ordered"
          if route=="long" then specs={specs[action_first and 2 or 1]} end
          local one=attach(separate and {specs[1]} or specs)
          local two=separate and attach({specs[2]})
          api.nvim_set_current_win(pane)
          if route=="focus" then api.nvim_set_current_win(host) end
          if route=="cycle" then
            api.nvim_set_current_win(host)
            api.nvim_set_current_win(pane)
          end
          replace()
          if route=="reverse" then two:detach() end
          one:detach()
          if route=="ordered" then two:detach() end
          api.nvim_set_current_win(host)
        else
          replace()
        end
      end
      function reset()
        local result={hit}
        for _,m in ipairs(api.nvim_buf_get_keymap(0,"n")) do
          if m.lhs=="j" or m.lhs=="jk" then result[#result+1]=m.lhs end
        end
        -- A widened rebind also occupies the visual, select and operator modes.
        vim.keymap.del("","j",{buffer=true})
        vim.keymap.del("","jk",{buffer=true})
        return result
      end
    ]])
    for _, mode in ipairs({ "n", "" }) do
      for _, short in ipairs({ false, true }) do
        for _, first in ipairs({ false, true }) do
          local function read(route, rebind)
            ui.exec("prepare(...)", mode, short, first, route, rebind)
            ui.input("j")
            vim.wait(25)
            local blocked = ui.rpc("nvim_get_mode").blocking
            ui.input("k")
            vim.wait(15)
            return { blocked, ui.exec("return reset()") }
          end
          local native = read("native")
          for _, route in ipairs({ "batch", "reverse", "ordered", "focus" }) do
            expect(native, read(route), vim.inspect({ mode, short, first, route }))
          end
          local long = { "jk", "n" }
          expect(
            read("native", long),
            read("batch", long),
            vim.inspect({ mode, short, first, "replace" })
          )
          if mode == "n" then
            for _, scope in ipairs({ "n", "" }) do
              local recreate = { "j", scope, true }
              expect(read("native", recreate), read("batch", recreate), "recreated short mapping")
            end
          else
            for _, scope in ipairs({ "", "n" }) do
              local key = { "j", scope }
              local control = read("native", key)
              for _, route in ipairs({ "batch", "reverse", "ordered", "long", "cycle" }) do
                expect(control, read(route, key), vim.inspect({ mode, short, first, scope, route }))
              end
            end
          end
        end
      end
    end
  end)
end

function cases.actions_host_prefix_order()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      vim.o.timeout = false
      local host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      local pane = api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      function setup(mode, suffix, route, reverse)
        local function short() hit = "short" end
        local function long() hit = "long" end
        local function replacement() hit = "replacement" end
        local function bind(key, fn)
          vim.keymap.set(mode, key, fn, {buffer=true,nowait=fn==short})
        end
        hit = ""
        local key = "j"..suffix
        if reverse then bind(key, long) end
        bind("j", short)
        if not reverse then bind(key, long) end
        local sub
        if route ~= "control" then
          sub=require("devon").actions.attach(0, {{key=route=="long" and key or "j",mode=mode,fn=error}},
            {winid=pane,help_key=false})
          api.nvim_set_current_win(pane)
          if route == "replace" then bind(key, replacement) end
          api.nvim_set_current_win(host)
          if route == "detach" then sub:detach() end
        end
        function finish()
          if sub then sub:detach() end
          assert(vim.fn.maparg(key,mode,false,true).callback==(route=="replace" and replacement or long))
          assert(vim.fn.maparg("j",mode,false,true).callback==short)
          vim.keymap.del(mode,key,{buffer=true})
          vim.keymap.del(mode,"j",{buffer=true})
          api.nvim_set_current_line("")
        end
      end
    ]])
    for _, pair in ipairs({ { "n", "k" }, { "i", "<F6>" }, { "c", "<F6>" }, { "i", "<C-i>" } }) do
      local mode, suffix = unpack(pair)
      for _, reverse in ipairs({ false, true }) do
        for _, route in ipairs({ "control", "detach", "live", "replace", "long" }) do
          ui.exec("setup(...)", mode, suffix, route, reverse)
          ui.input((mode == "n" and "" or mode == "i" and "i" or ":") .. "j")
          vim.wait(35)
          local blocked = ui.rpc("nvim_get_mode").blocking
          ui.input(suffix)
          vim.wait(30)
          local expected = reverse and "short" or (route == "replace" and "replacement" or "long")
          expect(
            { not reverse, expected },
            { blocked, ui.exec("return hit") },
            mode .. " " .. suffix .. " " .. route
          )
          ui.input("<Esc>")
          ui.eventually("normal", [[return {vim.fn.mode()=="n"}]])
          ui.exec("finish()")
        end
      end
    end
  end)
end

function cases.actions_input_priority_during_rebind()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      vim.o.timeout = false
      host = api.nvim_get_current_win()
      vim.cmd.vsplit()
      pane = api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      vim.keymap.set("!", "<F4>", function()
        api.nvim_exec_autocmds("User", {pattern="HostKeys"})
      end, {buffer=true})
      function prepare(mode, shared, action, order)
        local native = shared and "!" or mode
        local function bind(key, rhs, nowait)
          vim.keymap.set(native, key, rhs, {buffer=true, nowait=nowait})
        end
        if order == "short" then bind("jk", "LONG") end
        bind("j", "SHORT", true)
        if order == "long" then bind("jk", "LONG") end
        if action then
          sub = require("devon").actions.attach(0, {{mode=mode,key=action,fn=error}},
            {winid=pane,help_key=false})
        end
        local function replacement() return "USER" end
        vim.api.nvim_create_autocmd("User", {pattern="HostKeys",once=true,callback=function()
          if order == "new" then
            vim.keymap.set(native, "jk", replacement, {buffer=true,expr=true,desc="Host"})
          end
        end})
        function finish()
          if sub then sub:detach(); sub=nil end
          local function check(m)
            local live = vim.fn.maparg("jk", m, false, true)
            if order == "new" then
              assert(live.callback == replacement and live.expr == 1 and live.desc == "Host")
            else
              assert(live.rhs == "LONG")
            end
          end
          check(mode)
          if shared then check(mode=="i" and "c" or "i") end
          vim.keymap.del(native,"j",{buffer=true})
          vim.keymap.del(native,"jk",{buffer=true})
          api.nvim_set_current_line("")
        end
      end
    ]])
    for _, mode in ipairs({ "i", "c" }) do
      for _, shared in ipairs({ false, true }) do
        for _, pair in ipairs({ { "jl", "new" }, { "j", "long" }, { "jk", "short" } }) do
          local baseline
          for _, action in ipairs({ false, pair[1] }) do
            ui.exec("prepare(...)", mode, shared, action, pair[2])
            ui.input((mode == "i" and "i" or ":") .. "<F4>")
            vim.wait(45)
            ui.input("j")
            vim.wait(45)
            local blocked = ui.rpc("nvim_get_mode").blocking
            ui.input("k")
            local actual = { blocked, ui.exec("return vim.fn.getline(1) .. vim.fn.getcmdline()") }
            ui.input("<Esc>")
            ui.eventually("leave input", [[return {vim.fn.mode()=="n"}]])
            ui.exec("finish()")
            baseline = baseline or actual
            expect(baseline, actual, mode .. " " .. pair[1] .. " " .. pair[2])
          end
        end
      end
    end
  end)
end

function cases.actions_insert_prefix_isolation()
  with_input(function(ui)
    ui.exec([[
      local api=vim.api
      host=api.nvim_get_current_win()
      vim.cmd.vsplit()
      pane=api.nvim_get_current_win()
      api.nvim_set_current_win(host)
      hits=0
      vim.o.timeout=false
      vim.keymap.set("i","<F4>", function() vim.o.ignorecase=not vim.o.ignorecase end,{buffer=true})
      vim.keymap.set("i","<F5>", function() api.nvim_exec_autocmds("User",{pattern="NoMove"}) end,{buffer=true})
      function attach()
        sub=require("devon").actions.attach(0,{{mode="i",key="jk",fn=function() hits=hits+1 end}},
          {winid=pane,help_key=false})
      end
    ]])
    local function ordinary(keys, expected)
      ui.input("i" .. keys .. "j")
      -- A normal RPC would itself block behind an unfinished mapping.
      vim.wait(50)
      local state = ui.rpc("nvim_get_mode")
      if state.blocking then
        ui.input("<Esc>")
      end
      expect(false, state.blocking, "ordinary insert must not wait for jk")
      ui.eventually(
        "immediate insert",
        [[return { vim.fn.getline(1)==... and vim.fn.mode()=="i" }]],
        expected
      )
      ui.input("<Esc>")
      ui.eventually("leave insert", [[return { vim.fn.mode()=="n" }]])
      ui.exec("vim.api.nvim_set_current_line('')")
    end
    ordinary("<F4>", "j")
    ui.exec("attach()")
    ordinary("<F4>", "j")
    ordinary("<F5>", "j")
    for _, timing in ipairs({ "before", "after", "wait" }) do
      local redirect = [[
        local api, timing = vim.api, ...
        api.nvim_create_autocmd("User", { pattern="NoMove", callback=function()
          if timing == "before" then captured = vim.fn.getcharstr() end
          if timing == "wait" then vim.wait(15) end
          api.nvim_set_current_win(api.nvim_get_current_win() == pane and host or pane)
          if timing == "after" then captured = vim.fn.getcharstr() end
        end, once=true })
        hits, captured = 0, nil
      ]]
      ui.exec(redirect, timing)
      local keys = timing == "wait" and "<F5>" or "<F5>x"
      ui.input("i" .. keys .. "jk<Esc>")
      ui.eventually(
        "redirect with host read " .. timing,
        [[
        return { hits == 1 and vim.fn.getline(1) == "" and ( ... == "wait" or captured == "x"),
          { hits, vim.fn.getline(1), captured } }
      ]],
        timing
      )
      ui.exec(redirect, timing)
      ordinary(keys, "j")
      assert(timing == "wait" or ui.exec("return captured") == "x")
    end
    ui.exec([[
      hits = 0
      vim.o.timeout=true
      vim.keymap.set("i","j","USER",{buffer=true})
    ]])
    ordinary("<F4>", "USER")
    ui.exec([[
      vim.keymap.del("i","j",{buffer=true})
      vim.api.nvim_create_autocmd("User",{pattern="NoMove",once=true,
        callback=function() vim.api.nvim_set_current_win(pane) end})
    ]])
    ui.input("i<F5>jk<Esc>")
    ui.eventually("complete subscriber sequence", [[return { hits==1 and vim.fn.getline(1)=="" }]])
    ui.exec("sub:detach(); vim.api.nvim_set_current_win(host)")
    ordinary("<F4>", "j")
    ui.exec([[
      sub = require("devon").actions.attach(0, {{mode="i", key="𐀀k", fn=function() hits=hits+1 end}},
        {winid=pane,help_key=false})
    ]])
    ui.input("i<F4>𐀀k<Esc>")
    ui.eventually("replay complete UTF-8 characters", [[return {vim.fn.getline(1)=="𐀀k"}]])
    ui.exec("sub:detach()")
  end)
end

function cases.layout_default_q_after_mount_and_redirect()
  with_input(function(ui)
    ui.exec([[
      local api, code = vim.api, vim.api.nvim_create_buf(false, true)
      local pane, scratch
      local widget = {
        attach = function(_, ctx)
          if ctx.bufnr == scratch then
            assert(pane:set_buf(code, { attachment = "borrowed_readonly" }))
          end
        end,
        detach = function() end, destroy = function() end,
      }
      layout = require("devon").layout.new({ mode = "split", panes = { { name = "panel", widget = widget } } })
      pane = layout:pane("panel")
      scratch = pane:bufnr()
      assert(layout:open() and layout:focus("panel") and pane:bufnr() == code)
      inserted = false
      api.nvim_create_autocmd("InsertEnter", { callback = function() inserted = true end })
    ]])
    for attempt = 1, 2 do
      if attempt == 2 then
        ui.exec([[
          local api, pane = vim.api, layout:pane("panel")
          local target, final = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
          api.nvim_create_autocmd("BufEnter", { buffer = target, once = true,
            callback = function() api.nvim_win_set_buf(pane:winid(), final) end })
          assert(not pane:set_buf(target, { attachment = "borrowed_readonly" }))
          assert(pane:bufnr() == final)
        ]])
      end
      ui.input("qa")
      ui.eventually(
        "native recording follows the borrowed role",
        [[
        assert(layout:is_open() and not inserted, "implicit q intercepted native recording")
        return { vim.fn.reg_recording() == "a", vim.fn.mode(1) }
      ]]
      )
      ui.input("q")
      ui.eventually("stop recording", [[return { vim.fn.reg_recording() == "", vim.fn.mode(1) }]])
    end
    ui.exec("layout:destroy()")
  end)
end

function cases.layout_action_defaults_and_explicit_help()
  local code = code_buffer()
  vim.bo[code].modifiable = false
  devon.setup({ help_key = "zH" })
  for _, choice in ipairs({
    {},
    { close_keys = false, help_key = "g?" },
    { close_keys = {}, help_key = "" },
  }) do
    local layout = devon.layout.new({
      mode = "split",
      close_keys = choice.close_keys,
      panes = { { name = "code", role = "code", bufnr = code, help_key = choice.help_key } },
    })
    assert(layout:open() and layout:focus("code"))
    expect({}, mapping(code, "q"), "no implicit q on borrowed code")
    expect({}, mapping(code, "zH"), "no implicit host help on borrowed code")
    if choice.help_key == "g?" then
      keys("g?")
      assert(
        api.nvim_get_current_win() ~= layout:winid("code"),
        "explicit help works without actions"
      )
      keys("q")
    else
      expect({}, mapping(code, "g?"), "no implicit help")
    end
    layout:destroy()
  end
  local layout = devon.layout.new({ mode = "split", panes = { { name = "panel" } } })
  assert(layout:open() and layout:focus("panel"))
  expect(1, mapping(layout:pane("panel"):bufnr(), "zH").buffer, "display inherits host help")
  keys("q")
  expect(false, layout:is_open(), "display keeps default q")
  layout:destroy()
end

function cases.actions_reserved_prefixes_preflight_entire_batch()
  local bufnr = api.nvim_get_current_buf()
  vim.g.maplocalleader = "?"
  vim.keymap.set("n", "zZ", "<Nop>", { buffer = bufnr })
  local prior = mapping(bufnr, "zZ")
  for _, mode in ipairs({ "n", "v", "o", "", { "i", "x" } }) do
    for _, key in ipairs({ "?", "?x", "<Char-63>x", "<LocalLeader>x" }) do
      expect_error("reserved search prefix", function()
        devon.actions.attach(bufnr, {
          action("zZ", function() end),
          action(key, function() end, { mode = mode }),
        }, { help_key = false })
      end, "reverse search")
      expect(prior, mapping(bufnr, "zZ"), "invalid action leaves previous mapping untouched")
    end
  end
  for _, key in ipairs({ "?", "?x", "<Char-63>x", "<LocalLeader>x", "<Leader>x" }) do
    for _, opts in ipairs({ { close_keys = { "zZ", key } }, { help_key = key } }) do
      local layout
      local ok = pcall(function()
        layout = devon.layout.new(vim.tbl_extend("force", {
          mode = "split",
          panes = { { name = "code", role = "code", bufnr = bufnr } },
        }, opts))
        layout:open()
      end)
      assert(not ok, "layout accepted invalid key " .. key)
      expect(prior, mapping(bufnr, "zZ"), "invalid layout leaves previous mapping untouched")
      if layout then
        layout:destroy()
      end
    end
  end
  local layout = devon.layout.new({
    mode = "split",
    close_keys = { "q" },
    panes = {
      { name = "code", role = "code", bufnr = bufnr, actions = { action("q", function() end) } },
    },
  })
  expect_error("close key conflicts with explicit action", function()
    layout:open()
  end, "duplicate")
  expect({}, mapping(bufnr, "q"), "failed open rolls back close key")
  layout:destroy()
end

function cases.actions_search_in_all_native_modes()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      api.nvim_buf_set_lines(0, 0, -1, false, { "first", "a x b", "last" })
      search = { host = api.nvim_get_current_win(), tick = api.nvim_buf_get_changedtick(0), calls = 0 }
    ]])
    for _, phase in ipairs({ "before", "code", "host", "after" }) do
      if phase == "code" then
        ui.exec([[
          local f = search
          f.layout = require("devon").layout.new({ mode = "split", panes = {
            { name = "code", role = "code", bufnr = 0, actions = {
              { key = "g?", mode = { "n", "x", "o" }, fn = function() f.calls = f.calls + 1 end },
            } },
          } })
          assert(f.layout:open() and f.layout:focus("code"))
        ]])
        ui.input("g?")
        ui.eventually("legal g? action", [[return { search.calls == 1, search.calls }]])
      elseif phase == "host" then
        ui.exec("vim.api.nvim_set_current_win(search.host)")
      elseif phase == "after" then
        ui.exec("search.layout:destroy()")
      end
      for _, prefix in ipairs({ "", "v", "y" }) do
        ui.exec([[vim.fn.setreg("0", "unset"); vim.api.nvim_win_set_cursor(0,{3,0})]])
        ui.input(prefix .. "?x<CR>")
        ui.eventually(
          phase .. " reverse search " .. prefix,
          [[
          local prefix, phase = ...
          local api, fn, f = vim.api, vim.fn, search
          assert(api.nvim_buf_get_changedtick(0) == f.tick and f.calls == (phase == "before" and 0 or 1))
          local mode, pos = fn.mode(1), api.nvim_win_get_cursor(0)
          local ok = mode == (prefix == "v" and "v" or "n") and pos[1] == 2 and pos[2] == 2
          if prefix == "v" then ok = ok and fn.line("v") == 3 and fn.col("v") == 1 end
          if prefix == "y" then ok = ok and fn.getreg("0") == "x b" end
          return { ok, { mode, pos, fn.getreg("0") } }
        ]],
          prefix,
          phase
        )
        if prefix == "v" then
          ui.input("<Esc>")
          ui.eventually("leave selection", [[return { vim.fn.mode() == "n", vim.fn.mode() }]])
        end
      end
    end
  end)
end

function cases.actions_redirect_returns_first_key_to_native_parser()
  local bufnr = code_buffer({ "abcdef", "last" })
  local pane, sibling = shared_windows(bufnr)
  local calls, taken = {}, 0
  local function record()
    calls[#calls + 1] = { fn.mode(1), vim.v.count, vim.v.register }
    return fn.mode(1) == "no" and "$" or ""
  end
  local specs = {}
  for _, key in ipairs({ "zK", "<F6>" }) do
    local modes = { "n", "x", "o", "i", "c" }
    vim.keymap.set(modes, key, record, { buffer = bufnr, expr = true })
    specs[#specs + 1] = action(key, function()
      taken = taken + 1
    end, { mode = modes })
  end
  vim.keymap.set("n", "zR", "zK", { buffer = bufnr, remap = true })
  vim.keymap.set("n", "zG", record, { expr = true })
  vim.keymap.set("n", "?x", record, { expr = true, buffer = bufnr })
  for _, key in ipairs({ "zR", "zG" }) do
    specs[#specs + 1] = action(key, function()
      taken = taken + 1
    end)
  end
  local handle = devon.actions.attach(bufnr, specs, { winid = pane, help_key = false })
  keys("?x")
  expect(1, #calls, "user's existing search-prefix mapping remains intact")
  api.nvim_create_autocmd("User", {
    pattern = "DevonTestRedirectKey",
    callback = function()
      api.nvim_set_current_win(sibling)
    end,
  })
  for _, sequence in ipairs({
    '"b3zK',
    '"c2<F6>',
    "v4zK<Esc>",
    "yzK",
    "i<F6><Esc>",
    ":<F6><Esc>",
    '"a5zR',
    '"d6zG',
  }) do
    api.nvim_set_current_win(sibling)
    local before = #calls
    keys(sequence)
    expect(before + 1, #calls, "unsubscribed window preserves " .. sequence)
    local reference = calls[#calls]
    api.nvim_set_current_win(pane)
    keys("zK")
    taken = taken - 1
    expect(0, taken, "the pane dispatches once")
    api.nvim_exec_autocmds("User", { pattern = "DevonTestRedirectKey" })
    expect(sibling, api.nvim_get_current_win(), "non-nested switch reached ordinary window")
    keys(sequence)
    expect(before + 2, #calls, "redirect neither swallows nor duplicates " .. sequence)
    expect(reference, calls[#calls], "native mode, count and register for " .. sequence)
    expect(0, taken, "no action in ordinary window")
  end
  -- A change made while suspended also takes precedence when the pane is re-entered.
  api.nvim_set_current_win(pane)
  api.nvim_set_current_win(sibling)
  vim.keymap.set("n", "zK", "<Nop>", { buffer = bufnr, desc = "user replacement" })
  local replacement = mapping(bufnr, "zK")
  api.nvim_set_current_win(pane)
  expect(replacement, mapping(bufnr, "zK"), "re-entry respects a new mapping")
  handle:detach()
  expect(replacement, mapping(bufnr, "zK"), "teardown respects a new mapping")
end

function cases.actions_preserve_user_replacements_across_reflow()
  with_input(function(ui)
    ui.exec([[
      local api = vim.api
      bindings = { buf = api.nvim_get_current_buf(), calls = {} }
      local f = bindings
      function f.record(name)
        return function() f.calls[#f.calls+1] = name end
      end
      f.layout = require("devon").layout.new({
        mode = "float", hysteresis = 0,
        panes = { { name = "a" }, { name = "b", role = "code", bufnr = f.buf, actions = {
          { key = "zB", fn = f.record("action") }, { key = "zD", fn = f.record("removed") },
          { key = "zH", fn = f.record("hidden") }, { key = "zK", fn = f.record("kept") },
        } } },
      })
      assert(f.layout:open() and f.layout:focus("b"))
      assert(f.layout:orientation() == "horizontal")
      vim.keymap.set("n","zB",f.record("user"),{ buffer = f.buf })
      vim.keymap.del("n","zD",{ buffer = f.buf })
      assert(f.layout:focus("a"))
    ]])
    ui.resize(40, 12)
    ui.eventually(
      "hide code pane",
      [[
      local l = bindings.layout
      return { l:orientation() == "single" and not l:winid("b"), l:orientation() }
    ]]
    )
    ui.exec([[vim.keymap.set("n","zH",bindings.record("late"),{ buffer = bindings.buf })]])
    ui.resize(120, 40)
    ui.eventually(
      "recreate code pane",
      [[
      local l = bindings.layout
      return { l:orientation() == "horizontal" and l:winid("b") ~= nil, l:orientation() }
    ]]
    )
    ui.exec([[
      assert(bindings.layout:focus("b"))
      assert(vim.fn.maparg("zD","n") == "", "deleted mapping returned")
    ]])
    ui.input("zBzHzK")
    ui.eventually(
      "only unchanged actions return",
      [[
      local f = bindings
      if #f.calls < 3 then return { false, f.calls } end
      assert(vim.deep_equal(f.calls, {"user","late","kept"}), vim.inspect(f.calls))
      return { true }
    ]]
    )
    ui.exec([[
      local api, f = vim.api, bindings
      local pane, other = f.layout:pane("b"), api.nvim_create_buf(false,true)
      assert(pane:set_buf(other,{attachment="borrowed_readonly"}))
      assert(vim.fn.maparg("zB","n",false,true).callback, "new buffer should have its own action")
      assert(pane:set_buf(f.buf,{attachment="borrowed_readonly"}))
    ]])
    ui.input("zBzH")
    ui.eventually(
      "same pane remembers each buffer",
      [[
      local f = bindings
      if #f.calls < 5 then return { false, f.calls } end
      assert(vim.deep_equal(f.calls, {"user","late","kept","user","late"}), vim.inspect(f.calls))
      f.layout:destroy()
      return { true }
    ]]
    )
  end)
end

function cases.actions_partial_installation_and_user_removal()
  local bufnr = code_buffer()
  local first, second = shared_windows(bufnr)
  local specs = { action("zA", function() end), action("zB", function() end) }
  local opts = { winid = first, help_key = false }
  local before = api.nvim_get_autocmds({})
  with_replacement(vim.keymap, "set", function(set)
    return function(mode, key, ...)
      if key == "zB" then
        error("refused second mapping")
      end
      return set(mode, key, ...)
    end
  end, function()
    expect_error("partial installation", function()
      devon.actions.attach(bufnr, specs, opts)
    end, "refused second mapping")
  end)
  expect({}, mapping(bufnr, "zA"), "roll back the first installed mapping")
  expect(before, api.nvim_get_autocmds({}), "failed batch releases its watchers")
  local handle = devon.actions.attach(bufnr, specs, opts)
  vim.keymap.del("n", "zA", { buffer = bufnr })
  api.nvim_set_current_win(second)
  api.nvim_set_current_win(first)
  expect({}, mapping(bufnr, "zA"), "a user deletion also ends mapping ownership")
  expect(1, mapping(bufnr, "zB").buffer, "unaffected mapping reactivates")
  handle:detach()
  expect_error("explicit help collision", function()
    devon.actions.attach(bufnr, specs, { winid = first, help_key = "zB" })
  end, "duplicate")
  expect({}, mapping(bufnr, "zA"), "conflicting help is rejected before any installation")
end

function cases.actions_combined_modes_reactivate_independently()
  local bufnr = code_buffer()
  local first, second = shared_windows(bufnr)
  for combined, modes in pairs({
    [""] = { "n", "x", "s", "o" },
    v = { "x", "s" },
    ["!"] = { "i", "c" },
  }) do
    local function prior()
      return ""
    end
    vim.keymap.set(combined, "zB", prior, { buffer = bufnr, expr = true })
    local handle = devon.actions.attach(bufnr, {
      action("zB", function() end, { mode = combined }),
    }, { winid = first, help_key = false })
    for _ = 1, 2 do
      api.nvim_set_current_win(second)
      for _, mode in ipairs(modes) do
        expect(
          prior,
          mapping(bufnr, "zB", mode).callback,
          "sibling sees caller mapping in " .. mode
        )
      end
      api.nvim_set_current_win(first)
      for _, mode in ipairs(modes) do
        local callback = mapping(bufnr, "zB", mode).callback
        assert(callback and callback ~= prior, "Devon reactivates in " .. mode)
      end
    end
    handle:detach()
    for _, mode in ipairs(modes) do
      expect(prior, mapping(bufnr, "zB", mode).callback, "detach restores " .. mode)
      vim.keymap.del(mode, "zB", { buffer = bufnr })
    end
  end
end

function cases.actions_redirect_preserves_raw_control_keys()
  local bufnr = code_buffer()
  local pane, sibling = shared_windows(bufnr)
  api.nvim_create_autocmd("User", {
    pattern = "DevonTestRedirectControl",
    callback = function()
      api.nvim_set_current_win(sibling)
    end,
  })
  for _, pair in ipairs({ { "<C-I>", "<Tab>" }, { "<C-M>", "<CR>" }, { "<C-J>", "<NL>" } }) do
    local control, alias = unpack(pair)
    local calls = {}
    local function record(name)
      return function()
        calls[#calls + 1] = name
      end
    end
    vim.keymap.set("n", control, record(control), { buffer = bufnr })
    vim.keymap.set("n", alias, record(alias), { buffer = bufnr })
    local raw = mapping(bufnr, control).lhsraw
    local handle = devon.actions.attach(bufnr, {
      action(control, record("action")),
    }, { winid = pane, help_key = false })
    api.nvim_feedkeys(raw, "mx", false)
    api.nvim_exec_autocmds("User", { pattern = "DevonTestRedirectControl" })
    api.nvim_feedkeys(raw, "mx", false)
    keys(alias)
    api.nvim_set_current_win(pane)
    api.nvim_feedkeys(raw, "mx", false)
    handle:detach()
    expect(
      { "action", control, alias, "action" },
      calls,
      "preserve distinct " .. control .. " and " .. alias
    )
  end
end

function cases.actions_shared_dispatch_and_context()
  local actions = devon.actions
  local bufnr = code_buffer(row_text(8))
  local default_calls = {}
  local default_spec = action("zX", function(ctx)
    expect(api.nvim_get_current_win(), ctx.winid, "default action receives the active window")
    expect(bufnr, ctx.bufnr, "default action receives the shared buffer")
    default_calls[#default_calls + 1] = ctx.winid
  end)
  local fallback = actions.attach(bufnr, { default_spec })
  local dispatcher = mapping(bufnr, "zX").callback
  expect("function", type(dispatcher), "pre-open attach installs a local dispatcher")
  expect(0, mapping(bufnr, "zX").nowait, "the shared dispatcher defaults to nowait false")
  local first, second = shared_windows(bufnr)
  for _, winid in ipairs({ first, second }) do
    api.nvim_set_current_win(winid)
    keys("zX")
  end
  expect({ first, second }, default_calls, "two-argument attach dispatches in either window")

  local widget = detail_widget()
  local layout = console("float")
  local item = { label = "record at row 4" }
  local source_rows, candidate_reads = {}, 0
  local function candidate()
    candidate_reads = candidate_reads + 1
  end
  local source = {
    id_at = function(row)
      source_rows[#source_rows + 1] = { "id", row }
      return "record-" .. row
    end,
    item_at = function(row)
      source_rows[#source_rows + 1] = { "item", row }
      return item
    end,
    ids_in_range = candidate,
    marked_ids = candidate,
    col_at = candidate,
  }
  local first_calls = 0
  local first_handle = actions.attach(bufnr, {
    action("zX", function(ctx)
      first_calls = first_calls + 1
      expect(api.nvim_get_current_win(), ctx.winid, "explicit action receives the active window")
      expect(first, ctx.winid, "explicit action resolves the correct window")
      expect(bufnr, ctx.bufnr, "explicit context includes the shared buffer")
      expect("record-4", ctx.id, "context resolves the active window's 1-based row")
      assert(ctx.item == item, "context preserves the selected item identity")
      expect(3, ctx.count, "context carries the native mapping count")
      expect("detail", ctx.pane, "context carries the pane name")
      assert(
        ctx.widget == widget and ctx.layout == layout,
        "context preserves widget and layout identity"
      )
      expect(nil, ctx.ids, "candidate multi-selection is absent")
      expect(nil, ctx.col_id, "candidate column selection is absent")
      local fields = vim.tbl_keys(ctx)
      table.sort(fields)
      expect(
        { "bufnr", "count", "id", "item", "layout", "pane", "widget", "winid" },
        fields,
        "context exposes only committed fields"
      )
    end),
  }, { winid = first, source = source, pane = "detail", widget = widget, layout = layout })
  expect(dispatcher, mapping(bufnr, "zX").callback, "explicit attach reuses the dispatcher")
  api.nvim_win_set_cursor(first, { 4, 2 })
  api.nvim_win_set_cursor(second, { 7, 0 })
  api.nvim_set_current_win(first)
  keys("3zX")
  expect(1, first_calls, "explicit subscriber takes precedence over the default slot")
  expect({ first, second }, default_calls, "explicit dispatch leaves the fallback untouched")
  table.sort(source_rows, function(a, b)
    return a[1] < b[1]
  end)
  expect(
    { { "id", 4 }, { "item", 4 } },
    source_rows,
    "both committed source readers receive the active 1-based row"
  )
  expect(0, candidate_reads, "candidate selection source hooks are never called")

  api.nvim_set_current_win(second)
  keys("zX")
  expect({ first, second, second }, default_calls, "second window still falls back to the default")
  local second_calls = 0
  local second_handle = actions.attach(bufnr, {
    action("zX", function(ctx)
      second_calls = second_calls + 1
      expect(second, ctx.winid, "second explicit subscriber receives its own window")
      expect(api.nvim_get_current_win(), ctx.winid, "second explicit context uses live focus")
    end),
  }, { winid = second })
  keys("zX")
  expect(1, second_calls, "second explicit subscriber overrides its fallback")
  expect(dispatcher, mapping(bufnr, "zX").callback, "all three subscribers share one dispatcher")

  local before = api.nvim_buf_get_keymap(bufnr, "n")
  expect_error("duplicate default subscriber", function()
    actions.attach(bufnr, { action("zY", function() end), default_spec })
  end, "duplicate")
  expect(
    before,
    api.nvim_buf_get_keymap(bufnr, "n"),
    "duplicate default leaves all local maps intact"
  )
  second_handle:detach()
  keys("zX")
  expect(
    { first, second, second, second },
    default_calls,
    "default still serves a detached explicit window"
  )
  first_handle:detach()
  fallback:detach()
  expect({}, mapping(bufnr, "zX"), "last subscriber removes the previously absent mapping")
  layout:destroy()
end

function cases.actions_reused_initial_buffer()
  local buf, id = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local function bind(nowait)
    return devon.actions.attach(
      buf,
      { action("j", function() end, { nowait = nowait }) },
      { winid = id, help_key = false }
    )
  end
  local function wipe()
    api.nvim_buf_delete(buf, { force = true })
  end
  local before = api.nvim_get_autocmds({})
  for _, route in ipairs({ "normal", "silent", "immediate" }) do
    local old = bind(false)
    if route == "normal" then
      wipe()
    else
      without_nested_events(wipe)
    end
    expect(buf, api.nvim_get_current_buf(), "Neovim reuses the initial number")
    assert(not mapping(buf, "j").callback)
    if route ~= "immediate" then
      api.nvim_exec_autocmds("SafeState", {})
      scheduled_checkpoint()
      expect(before, api.nvim_get_autocmds({}), "release subscription on " .. route)
    end
    local replacement = bind(true)
    old:detach()
    scheduled_checkpoint()
    expect(1, mapping(buf, "j").nowait, "late cleanup cannot retire replacement")
    replacement:detach()
    expect(before, api.nvim_get_autocmds({}), "release replacement")
  end
  local keep = bind(false)
  local callback = mapping(buf, "j").callback
  vim.cmd("file retained-buffer")
  scheduled_checkpoint()
  expect(callback, mapping(buf, "j").callback, "rename retains binding")
  vim.cmd.enew()
  api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, command = "throw 'veto'" })
  expect_error("native wipe veto", function()
    api.nvim_win_call(id, wipe)
  end, "veto")
  scheduled_checkpoint()
  assert(api.nvim_buf_is_valid(buf))
  api.nvim_win_set_buf(id, buf)
  expect(callback, mapping(buf, "j").callback, "veto retains binding")
  keep:detach()
  assert(not mapping(buf, "j").callback)
end

function cases.actions_missed_close()
  for _, route in ipairs({ "replace", "other", "user", "wipe" }) do
    local bufnr = code_buffer()
    local first, second = shared_windows(bufnr)
    local before = api.nvim_get_autocmds({})
    local function bind(id, nowait)
      return devon.actions.attach(
        bufnr,
        { action("j", function() end, { nowait = nowait }) },
        { winid = id, help_key = false }
      )
    end
    local old = bind(second, false)
    local current = route == "other" and bind(first, false)
    api.nvim_set_current_win(second)
    if route == "user" then
      vim.keymap.set("n", "j", "gj", { buffer = bufnr })
    end
    without_nested_events(function()
      if route == "wipe" then
        api.nvim_buf_delete(bufnr, { force = true })
      else
        api.nvim_win_close(second, true)
      end
    end)
    if route == "replace" then
      current = bind(first, true)
      old:detach()
      expect(1, mapping(bufnr, "j").nowait, "late detach preserves replacement")
    end
    api.nvim_exec_autocmds("SafeState", {})
    scheduled_checkpoint()
    if current then
      assert(mapping(bufnr, "j").callback, "keep surviving subscription")
      current:detach()
    elseif route == "user" then
      expect("gj", mapping(bufnr, "j").rhs, "keep the user's edit")
    else
      assert(not api.nvim_buf_is_valid(bufnr))
    end
    expect(before, api.nvim_get_autocmds({}), "release observers after " .. route)
    old:detach()
  end
end

function cases.actions_atomic_duplicate_and_nowait_rejection()
  local bufnr = code_buffer()
  local first, second = shared_windows(bufnr)
  local calls = {}
  local function record(key)
    return function()
      calls[#calls + 1] = key
    end
  end
  vim.keymap.set("n", "zY", "<Nop>", { buffer = bufnr, desc = "caller local mapping" })
  vim.keymap.set("x", "zY", "<Nop>", { buffer = bufnr, desc = "caller visual mapping" })
  local existing = devon.actions.attach(bufnr, {
    action("zX", record("default")),
    action("zZ", record("nowait"), { nowait = true }),
  }, { winid = first })
  expect(0, mapping(bufnr, "zX").nowait, "unspecified nowait is false")
  expect(1, mapping(bufnr, "zZ").nowait, "explicit nowait is true")
  local function snapshot()
    return {
      normal = api.nvim_buf_get_keymap(bufnr, "n"),
      visual = api.nvim_buf_get_keymap(bufnr, "x"),
    }
  end
  local before = snapshot()
  local unexpected = record("rejected")
  local first_spec = action("zY", unexpected)
  for _, attempt in ipairs({
    {
      name = "duplicate mode/key across mode lists",
      reason = "duplicate",
      specs = { action("zY", unexpected, { mode = { "x", "n" } }), first_spec },
    },
    {
      name = "true nowait conflicts with the existing false slot",
      reason = "nowait",
      specs = { first_spec, action("zX", unexpected, { nowait = true }) },
    },
    {
      name = "implicit false nowait conflicts with the existing true slot",
      reason = "nowait",
      specs = { first_spec, action("zZ", unexpected) },
    },
  }) do
    expect_error(attempt.name, function()
      devon.actions.attach(bufnr, attempt.specs, { winid = second })
    end, attempt.reason)
    expect(before, snapshot(), attempt.name .. " leaves every native mapping unchanged")
  end

  api.nvim_set_current_win(second)
  keys("zXzZ")
  expect({}, calls, "rejected attachments leave no subscriber in the second window")
  api.nvim_set_current_win(first)
  keys("zXzZ")
  expect({ "default", "nowait" }, calls, "both existing action slots still dispatch")
  local valid = devon.actions.attach(bufnr, {
    first_spec,
    action("zX", record("second"), { nowait = false }),
    action("zZ", record("second nowait"), { nowait = true }),
  }, { winid = second })
  api.nvim_set_current_win(second)
  keys("zXzZ")
  expect(
    { "default", "nowait", "second", "second nowait" },
    calls,
    "a compatible retry can acquire every slot"
  )
  valid:detach()
  existing:detach()
end

function cases.actions_mapping_restoration_in_both_orders()
  for _, order in ipairs({ { 1, 2 }, { 2, 1 } }) do
    new_grid(120, 40)
    local bufnr = code_buffer()
    local observer = api.nvim_create_buf(false, true)
    local lua_calls, replacement_calls = 0, 0
    local function saved_callback()
      lua_calls = lua_calls + 1
      return "<Ignore>"
    end
    vim.keymap.set("n", "zX", saved_callback, {
      buffer = bufnr,
      expr = true,
      nowait = true,
      silent = true,
      desc = "original Lua callback",
    })
    vim.keymap.set("n", "zY", "<Cmd>let b:devon_test_restored = 1<CR>", {
      buffer = bufnr,
      remap = true,
      desc = "original string RHS",
    })
    vim.keymap.set("n", "zI", "<Nop>", { desc = "inherited global" })
    local saved_lua, saved_string = mapping(bufnr, "zX"), mapping(bufnr, "zY")
    expect(saved_callback, saved_lua.callback, "Lua mapping fixture uses its exact callback")
    expect(0, mapping(bufnr, "zI").buffer, "inherited fixture starts without a local mapping")
    expect({}, mapping(bufnr, "zM"), "absent fixture starts without a mapping")
    local first, second = shared_windows(bufnr)
    local wins, handles, dispatches = { first, second }, {}, {}
    local maps = { "zX", "zY", "zI", "zM", "zQ", "zR" }
    for index, winid in ipairs(wins) do
      local specs = vim.tbl_map(function(key)
        return action(key, function(ctx)
          dispatches[#dispatches + 1] = ctx.winid
        end)
      end, maps)
      handles[index] = devon.actions.attach(bufnr, specs, { winid = winid })
    end
    local owned = {}
    for _, key in ipairs(maps) do
      owned[key] = mapping(bufnr, key)
      expect(1, owned[key].buffer, "dispatcher is local for " .. key)
      expect("function", type(owned[key].callback), "dispatcher callback is installed for " .. key)
    end

    vim.keymap.set(
      "n",
      "zI",
      "<Cmd>let g:devon_test_global = 2<CR>",
      { desc = "current inherited global" }
    )
    vim.keymap.set("n", "zM", "<Nop>", { desc = "global added while attached" })
    vim.keymap.set("n", "zR", function()
      replacement_calls = replacement_calls + 1
    end, { buffer = bufnr, desc = owned.zR.desc })
    local replacement = mapping(bufnr, "zR")
    assert(replacement.callback ~= owned.zR.callback, "user replacement has a different callback")

    -- Keep the surviving subscription active while checking dispatcher identity.
    api.nvim_set_current_win(wins[order[2]])
    handles[order[1]]:detach()
    for _, key in ipairs(maps) do
      expect(
        key == "zR" and replacement or owned[key],
        mapping(bufnr, key),
        "first detach preserves live mapping " .. key
      )
    end
    api.nvim_set_current_win(wins[order[2]])
    keys("zX")
    expect(
      { wins[order[2]] },
      dispatches,
      "remaining subscriber still dispatches after first detach"
    )
    handles[order[2]]:detach()
    expect(
      saved_lua,
      mapping(bufnr, "zX"),
      "last detach restores exact local Lua callback and flags"
    )
    expect(
      saved_string,
      mapping(bufnr, "zY"),
      "last detach restores exact local string RHS and flags"
    )
    expect(
      mapping(observer, "zI"),
      mapping(bufnr, "zI"),
      "detach re-exposes the current inherited global"
    )
    expect(
      mapping(observer, "zM"),
      mapping(bufnr, "zM"),
      "detach exposes a global added to a formerly absent slot"
    )
    expect({}, mapping(bufnr, "zQ"), "detach removes an originally absent dispatcher")
    expect(replacement, mapping(bufnr, "zR"), "last detach leaves the user's replacement untouched")
    keys("zXzYzIzR")
    expect(1, lua_calls, "the original Lua callback runs after detach")
    expect(1, vim.b[bufnr].devon_test_restored, "the original string RHS runs after detach")
    expect(2, vim.g.devon_test_global, "the current inherited global mapping runs after detach")
    expect(1, replacement_calls, "the later user replacement runs after detach")
    vim.keymap.del("n", "zI")
    vim.keymap.del("n", "zM")
  end
end

function cases.actions_detach_restores_each_control_key_alias()
  for _, pair in ipairs({ { "<C-I>", "<Tab>" }, { "<C-J>", "<NL>" }, { "<C-M>", "<CR>" } }) do
    local control, alias = unpack(pair)
    for _, bind_control in ipairs({ true, false }) do
      local key, replacement = control, alias
      if not bind_control then
        key, replacement = alias, control
      end
      for _, prior_local in ipairs({ true, false }) do
        local bufnr = code_buffer()
        api.nvim_set_current_buf(bufnr)
        local prior_calls, caller_calls = 0, 0
        -- A local control mapping initially supplies both halves of the pair.
        local prior_key = prior_local and control or key
        vim.keymap.set("n", prior_key, function()
          prior_calls = prior_calls + 1
        end, { buffer = prior_local and bufnr or nil, desc = "prior " .. prior_key })
        local prior = mapping(bufnr, key)
        local handle = devon.actions.attach(bufnr, {
          action(key, function() end),
        }, { help_key = false })
        local dispatcher = mapping(bufnr, key).callback
        assert(dispatcher ~= prior.callback, "the action installs a different callback")
        if bind_control then
          expect(dispatcher, mapping(bufnr, alias).callback, "control action installs its alias")
        end
        vim.keymap.set("n", replacement, function()
          caller_calls = caller_calls + 1
        end, { buffer = bufnr, desc = "later " .. replacement })
        local later = mapping(bufnr, replacement)
        local raw_control = mapping(bufnr, control).lhsraw
        expect(dispatcher, mapping(bufnr, key).callback, "replacement changes only one half")
        handle:detach()
        expect(later, mapping(bufnr, replacement), "detach preserves the caller's " .. replacement)
        expect(prior, mapping(bufnr, key), "detach restores the prior " .. key)
        for _, map in ipairs(api.nvim_buf_get_keymap(bufnr, "n")) do
          assert(map.callback ~= dispatcher, "no local mapping retains the detached dispatcher")
        end
        api.nvim_feedkeys(raw_control, "mx", false)
        keys(alias)
        expect(1, caller_calls, "the later mapping runs once")
        expect(1, prior_calls, "the prior mapping runs once")
        if not prior_local then
          vim.keymap.del("n", prior_key)
        end
      end
    end
  end
end

function cases.actions_detach_cleans_the_alias_after_a_primary_only_replacement()
  for _, pair in ipairs({ { "<C-I>", "<Tab>" }, { "<C-J>", "<NL>" }, { "<C-M>", "<CR>" } }) do
    local control, alias = unpack(pair)
    local bufnr = code_buffer()
    api.nvim_set_current_buf(bufnr)
    local handle = devon.actions.attach(bufnr, {
      action(control, function() end),
    }, { help_key = false })
    local dispatcher = assert(mapping(bufnr, control).callback)
    local simplified = mapping(bufnr, alias)
    expect(dispatcher, simplified.callback, "the control action installs both halves")
    -- Restoring the simplified dictionary makes that half independent in Neovim.
    fn.mapset("n", false, simplified)

    local calls = 0
    vim.keymap.set("n", control, function()
      calls = calls + 1
    end, { buffer = bufnr, desc = "replacement primary key" })
    local replacement = mapping(bufnr, control)
    expect(dispatcher, mapping(bufnr, alias).callback, "the simplified half still belongs to Devon")
    handle:detach()
    expect(replacement, mapping(bufnr, control), "detach keeps the replacement primary mapping")
    expect({}, mapping(bufnr, alias), "detach removes the stale simplified mapping")
    for _, map in ipairs(api.nvim_buf_get_keymap(bufnr, "n")) do
      assert(map.callback ~= dispatcher, "no local mapping retains the detached dispatcher")
    end
    api.nvim_feedkeys(replacement.lhsraw, "mx", false)
    expect(1, calls, "the caller's primary mapping still runs")
  end
end

function cases.actions_detach_uses_the_original_localleader()
  local bufnr = code_buffer()
  api.nvim_set_current_buf(bufnr)
  vim.g.maplocalleader = ","
  local original_calls, action_calls, later_calls = 0, 0, 0
  vim.keymap.set("n", ",x", function()
    original_calls = original_calls + 1
  end, { buffer = bufnr })
  local original = mapping(bufnr, ",x")
  local handle = devon.actions.attach(bufnr, {
    action("<LocalLeader>x", function()
      action_calls = action_calls + 1
    end),
  }, { help_key = false })
  keys(",x")
  expect(1, action_calls, "action maps the original local leader")

  vim.g.maplocalleader = ";"
  vim.keymap.set("n", ";x", function()
    later_calls = later_calls + 1
  end, { buffer = bufnr })
  local later = mapping(bufnr, ";x")
  handle:detach()
  expect(original, mapping(bufnr, ",x"), "detach restores the mapping at the original leader")
  expect(later, mapping(bufnr, ";x"), "detach preserves the mapping at the new leader")
  keys(",x;x")
  expect(1, original_calls, "the restored original leader mapping runs")
  expect(1, later_calls, "the new leader mapping still runs")
  expect(1, action_calls, "neither leader dispatches the detached action")
end

function cases.actions_help_needs_space()
  local origin = api.nvim_get_current_win()
  local buffers = api.nvim_list_bufs()
  local specs = { action("zX", function() end) }
  expect_silent_refusal(function()
    local handle = devon.actions.attach(0, specs, { avail_height = 0 })
    expect(nil, handle:open_help(), "no space for help")
    handle:detach()
  end)
  expect(buffers, api.nvim_list_bufs(), "refused help allocates no scratch buffer")
  expect({}, mapping(0, "g?"), "detach releases the help binding after refusal")

  devon.setup()
  local watchers = api.nvim_get_autocmds({})
  local handle = devon.actions.attach(0, specs, { avail_height = 6 })
  local help = assert(handle:open_help(), "six rows fit help")
  assert(help:is_open() and api.nvim_win_is_valid(help:winid()))
  help:destroy()
  handle:detach()
  scheduled_checkpoint()
  expect(origin, api.nvim_get_current_win(), "help restores focus")
  expect(buffers, api.nvim_list_bufs(), "help releases its scratch buffer")
  expect(watchers, api.nvim_get_autocmds({}), "help releases its observers")
end

function cases.actions_help_refits_open_document()
  devon.setup()
  local before = api.nvim_get_autocmds({})
  local origin = api.nvim_get_current_win()
  local specs = { action("k", function() end, { desc = ("·"):rep(6) }) }
  local opts = { padding = 0, width = 8, help_key = false, icons = "ascii" }
  for _, direct in ipairs({ true, false }) do
    local binding = not direct and devon.actions.attach(0, specs, opts)
    local help = assert(direct and devon.help(specs, opts) or binding:open_help())
    local id = help:winid()
    local function check(expected)
      api.nvim_exec_autocmds("SafeState", {})
      scheduled_checkpoint()
      expect(id, help:winid(), "preserve native help window")
      expect(id, api.nvim_get_current_win(), "preserve help focus")
      expect({ expected }, lines(help:bufnr()), "refit visible help")
    end
    local full = "k " .. specs[1].desc
    check(full)
    vim.wo[id].number = true
    check("k ·>")
    expect(4, fn.getwininfo(id)[1].textoff, "keep host gutter")
    vim.wo[id].number = false
    check(full)
    vim.o.ambiwidth = "double"
    check("k ··>")
    vim.o.ambiwidth = "single"
    check(full)
    fn.setcellwidths({ { 183, 183, 2 } })
    check("k ··>")
    help:update({ width = 14 })
    check(full)
    fn.setcellwidths({})
    help:update({ width = 5 })
    check("k ··>")
    help:close()
    id = assert(help:open())
    help:update({ width = 8 })
    check(full)
    vim.o.ambiwidth = "double"
    api.nvim_exec_autocmds("SafeState", {})
    help:destroy()
    vim.o.ambiwidth = "single"
    if binding then
      binding:detach()
    end
    scheduled_checkpoint()
    expect(origin, api.nvim_get_current_win(), "restore original focus")
    expect(before, api.nvim_get_autocmds({}), "release all help listeners")
  end
end

function cases.actions_help_window_and_focus()
  local origin = new_grid(120, 40)
  local bufnr = api.nvim_get_current_buf()
  local other = api.nvim_open_win(0, false, { win = origin, split = "left" })
  local tab = api.nvim_get_current_tabpage()
  local reverse_search = mapping(bufnr, "?")
  local specs = { action("zX", function() end) }
  local handle = devon.actions.attach(bufnr, specs, { winid = origin })
  expect(1, mapping(bufnr, "g?").buffer, "g? is the default local help mapping")
  expect(reverse_search, mapping(bufnr, "?"), "help preserves native reverse search")
  local help = handle:open_help()
  local help_win = assert(help:winid(), "open_help returns a live DevonWin")
  expect(true, help:is_open(), "the help handle reports open state")
  expect(help_win, help:open(), "the returned help window supports idempotent open")
  local zindex = api.nvim_win_get_config(help_win).zindex
  expect(80, zindex, "help uses its default zindex")
  assert(zindex < 100, "help stays below completion UI")
  expect(help_win, api.nvim_get_current_win(), "help receives focus")
  api.nvim_set_current_win(other)
  assert(help:focus())
  help:close()
  expect(false, help:is_open(), "help closes through its window handle")
  expect(origin, api.nvim_get_current_win(), "focused help restores its recorded window")
  expect(tab, api.nvim_get_current_tabpage(), "focused help restores its recorded tabpage")
  help:destroy()

  help = handle:open_help()
  api.nvim_set_current_win(other)
  help:destroy()
  expect(other, api.nvim_get_current_win(), "background help teardown preserves user focus")

  api.nvim_set_current_win(origin)
  keys("g?")
  help_win = api.nvim_get_current_win()
  assert(help_win ~= origin, "the default help mapping opens and enters a window")
  expect(80, api.nvim_win_get_config(help_win).zindex, "mapped help uses the help zindex")
  api.nvim_win_close(help_win, true)
  handle:detach()
  expect({}, mapping(bufnr, "g?"), "detach releases the default help mapping")

  local code = code_buffer()
  local token = devon.buf.attach(code, "borrowed_readonly", { role = "code" })
  api.nvim_win_set_buf(origin, code)
  local original_help = mapping(code, "g?")
  local code_handle = devon.actions.attach(code, specs, { winid = origin, role = "code" })
  expect(true, vim.bo[code].modifiable, "borrowed help fixture remains editable to its caller")
  expect(1, mapping(code, "zX").buffer, "code can attach caller actions")
  expect(
    original_help,
    mapping(code, "g?"),
    "borrowed editable code skips the default help mapping"
  )
  expect(reverse_search, mapping(code, "?"), "borrowed editable code keeps native reverse search")
  code_handle:detach()
  devon.buf.detach(code, token)
end

local function takeover_widget()
  local widget = {}
  local ns = api.nvim_create_namespace("")
  local calls = { contexts = {}, detached = {}, disposed = {}, destroyed = 0, acted = 0 }
  local live, writer = {}, nil

  function widget._can_attach(info)
    local display = info.attachment == "lent_display" or info.attachment == "owned_display"
    return display and info.role ~= "code", writer
  end

  function widget:attach(ctx)
    calls.contexts[#calls.contexts + 1] = ctx
    if not self.skip_writer then
      writer = writer or devon.buf.attach(ctx.bufnr, ctx.attachment, { ns = ns })
    end
    live[ctx] = true
    if self.before_dispose_registration then
      self.before_dispose_registration(ctx)
    end
    ctx.on_dispose(function()
      live[ctx] = nil
      calls.disposed[ctx] = true
      if not next(live) then
        devon.buf.detach(ctx.bufnr, writer)
        writer = nil
      end
    end)
    ctx._set_right_chrome({ { "+2 cols", "DevonDim" } })
    if self.on_attach then
      self.on_attach(ctx)
    end
  end

  function widget:detach(ctx)
    assert(calls.disposed[ctx], "detach receives its context after disposal")
    calls.detached[#calls.detached + 1] = ctx
  end

  function widget:destroy()
    calls.destroyed = calls.destroyed + 1
  end

  return widget, calls, ns
end

local function takeover_fixture(mode, shape, on_pane_rebind)
  local host = new_grid(120, 40)
  local original = shape ~= "owned" and code_buffer(row_text(50)) or nil
  local widget, calls, ns = takeover_widget()
  local primary = {
    name = "primary",
    bufnr = original,
    title = "Rows",
    actions = {
      action("zX", function()
        calls.acted = calls.acted + 1
      end, { desc = "Inspect" }),
    },
  }
  if shape ~= "empty" then
    primary.widget = widget
  end
  local panes = { primary }
  if shape == "shared" then
    panes[2] = { name = "detail", bufnr = original, widget = widget, title = "Shared" }
  elseif shape == "single" then
    panes[2] = { name = "detail" }
  end
  local layout = console(mode, {
    orientation = shape == "shared" and "horizontal" or "single",
    panes = panes,
    on_pane_rebind = on_pane_rebind,
  })
  assert(layout:open())
  local pane = layout:pane("primary")
  if not original then
    original = pane:bufnr()
    local doc = { lines = {} }
    for index, content in ipairs(row_text(50)) do
      doc.lines[index] = { text = content, spans = {} }
    end
    devon.render.apply(original, ns, doc)
  end
  return {
    host = host,
    layout = layout,
    pane = pane,
    state = pane._pane,
    winid = assert(pane:winid()),
    original = original,
    widget = widget,
    calls = calls,
    ns = ns,
    lost = 0,
    make_binding = function()
      return devon.buf.create_scratch({ attachment = "owned_editable", role = "prompt" })
    end,
  }
end

local function start_takeover(fixture, on_lost)
  return fixture.pane:_takeover(function()
    fixture.temp = fixture.make_binding()
    return fixture.temp
  end, function(...)
    expect(0, select("#", ...), "on_lost receives no arguments")
    fixture.lost = fixture.lost + 1
    expect(nil, fixture.state.lease, "lost lease is cleared before on_lost")
    expect(false, api.nvim_buf_is_valid(fixture.temp), "temporary buffer disposed before on_lost")
    if on_lost then
      on_lost()
    end
  end)
end

local function pane_view(winid, row, top)
  return api.nvim_win_call(winid, function()
    if row then
      fn.winrestview({ lnum = row, topline = top, col = 2 })
    end
    return fn.winsaveview()
  end)
end

local function successor_actions(bufnr)
  for _, lhs in ipairs({ "q", "zX" }) do
    vim.keymap.set("n", lhs, function() end, { buffer = bufnr, desc = "successor " .. lhs })
  end
end

local function expect_successor(fixture, bufnr, view, writer, attachment)
  expect(bufnr, api.nvim_win_get_buf(fixture.winid), "successor remains displayed")
  expect(bufnr, fixture.pane:bufnr(), "pane reports the successor buffer")
  expect(attachment, fixture.state.attachment, "pane tracks the successor attachment")
  expect(view, pane_view(fixture.winid), "successor view survives loss")
  expect("successor q", mapping(bufnr, "q").desc, "successor close mapping survives")
  expect("successor zX", mapping(bufnr, "zX").desc, "successor action survives")
  assert(
    rawequal(writer, devon.buf.record(bufnr).writer_token),
    "successor retains its exact writer"
  )
end

local function expect_takeover_loss(fixture, count)
  expect(1, fixture.lost, "on_lost fires exactly once")
  expect(nil, fixture.state.lease, "lease is cleared")
  expect(nil, fixture.state.widget, "original widget stays detached")
  assert(rawequal(fixture.widget, fixture.state.suspended_widget), "layout retains original widget")
  expect(count or 1, #fixture.calls.contexts, "no unexpected widget attachment")
  expect(false, api.nvim_buf_is_valid(fixture.temp), "temporary resource was reclaimed")
end

function cases.layout_atomic_mount_and_binding_right_chrome()
  for _, mode in ipairs(modes) do
    local f = takeover_fixture(mode)
    local first = f.calls.contexts[1]
    expect("lent_display", first.attachment, "context exposes effective attachment")
    expect("panel", first.role, "context exposes effective role")
    local hints = devon.actions.hints({ action("zX", function() end, { desc = "Inspect" }) })
    f.pane:set_chrome("right", hints)
    local function surface()
      return mode == "float" and fragments_text(api.nvim_win_get_config(f.winid).footer or {})
        or vim.wo[f.winid].winbar
    end
    contains(surface(), "Inspect", "right chrome keeps action hints")
    contains(surface(), "+2 cols", "right chrome includes the widget contribution")
    expect(2, #hints, "composing fragments does not mutate action hints")
    expect(
      "zX Inspect  +2 cols",
      fragments_text(f.state.win.chrome_slots.right),
      "combined hint separator"
    )
    f.pane:set_chrome("right", {})
    expect(
      "+2 cols",
      fragments_text(f.state.win.chrome_slots.right),
      "empty base adds no separator"
    )
    f.pane:set_chrome("right", hints)

    local err = {}
    local rejected = {
      attach = function()
        error("incompatible widget was attached")
      end,
      detach = function() end,
      destroy = function() end,
    }
    rejected._can_attach = function(info)
      expect(
        { bufnr = f.original, attachment = "lent_display", role = "panel" },
        info,
        "preflight target"
      )
      return false
    end
    local binding = f.state.binding
    expect_error("mount refusal", function()
      f.pane:mount(rejected)
    end, "cannot attach")
    rejected._can_attach = function()
      error(err, 0)
    end
    local ok, got = pcall(f.pane.mount, f.pane, rejected)
    assert(not ok and rawequal(got, err), "mount propagates preflight errors unchanged")
    assert(rawequal(binding, f.state.binding), "refused mounts preserve the current binding")
    expect(0, #f.calls.detached, "refused mounts did not detach the original widget")

    local replacement = {
      attach = function(_, ctx)
        ctx._set_right_chrome({ { "+1 col", "DevonDim" } })
      end,
      detach = function() end,
      destroy = function() end,
    }
    f.pane:mount(replacement)
    assert(rawequal(first, f.calls.detached[1]), "detach gets the disposed context identity")
    first._set_right_chrome({ "stale" })
    local live = surface()
    contains(live, "Inspect", "base hints survive replacement")
    contains(live, "+1 col", "replacement contributes to right chrome")
    assert(not live:find("+2 cols", 1, true) and not live:find("stale", 1, true))
    f.pane:mount(nil)
    contains(surface(), "Inspect", "unmount clears only widget chrome")
    assert(not surface():find("+1 col", 1, true))
    f.layout:destroy()
    f.widget:destroy()
  end
end

function cases.layout_takeover_release_and_preflight()
  for _, mode in ipairs(modes) do
    local f = takeover_fixture(mode, mode == "float" and "owned" or nil)
    if mode == "float" then
      f.widget._can_attach = nil
      local attach = f.widget.attach
      f.widget.attach = function(widget, ctx)
        return api.nvim_win_call(ctx.winid, function()
          return api.nvim_buf_call(ctx.bufnr, function()
            return attach(widget, ctx)
          end)
        end)
      end
    end
    api.nvim_set_current_win(f.host)
    local focus = { tabpage = api.nvim_get_current_tabpage(), winid = f.host }
    local view = pane_view(f.winid, 22, 18)
    local lease = start_takeover(f)
    expect(f.temp, lease.temp_bufnr, "lease exposes its temporary buffer")
    expect(f.winid, lease.winid, "lease exposes its pane window")
    expect(focus, lease.orig_focus, "lease captures focus before takeover")
    expect(true, lease:is_current(), "lease owns the displayed temporary buffer")
    expect(f.temp, f.pane:bufnr(), "takeover displays the temporary buffer")
    expect(false, lease.released, "active lease has no release result")
    expect(true, vim.bo[f.temp].modifiable, "temporary scratch is editable while displayed")
    expect({}, mapping(f.original, "q"), "layout close mapping is suspended")
    expect({}, mapping(f.original, "zX"), "pane actions are suspended")
    expect({}, mapping(f.temp, "q"), "layout close keys are absent from temporary buffer")
    expect({}, mapping(f.temp, "zX"), "pane actions are absent from temporary buffer")
    expect_error("parallel takeover", function()
      f.pane:_takeover(function()
        error("factory called")
      end)
    end, "already has")
    expect(true, lease:release(), "live lease restores original")
    expect(true, lease:release(), "repeat release returns the settled result")
    expect(true, lease.released, "release publishes settled state")
    expect(false, lease:is_current(), "a released lease cannot authorize new work")
    expect(true, lease.release_result, "release records restoration")
    expect(nil, f.state.lease, "release clears the live lease")
    expect(nil, f.state.suspended_widget, "the original widget is mounted again")
    expect(0, f.lost, "successful release does not signal loss")
    expect(2, #f.calls.contexts, "release reattaches the widget once")
    expect(view, pane_view(f.winid), "release restores the original view")
    expect(1, mapping(f.original, "q").buffer, "release restores layout close keys")
    expect(1, mapping(f.original, "zX").buffer, "release restores pane actions")
    expect(false, api.nvim_buf_is_valid(f.temp), "release destroys the temporary scratch")
    f.layout:close()
    expect_error("closed pane takeover", function()
      f.pane:_takeover(function()
        error("factory called")
      end)
    end, "open, visible")
    f.layout:destroy()
  end

  local f = takeover_fixture("float", "single")
  local hidden = f.layout:pane("detail")
  expect_error("hidden pane takeover", function()
    hidden:_takeover(function()
      error("factory called")
    end)
  end, "open, visible")
  local code = code_buffer()
  assert(f.pane:set_buf(code, { attachment = "borrowed_readonly" }))
  expect_error("borrowed pane takeover", function()
    f.pane:_takeover(function()
      error("factory called")
    end)
  end, "requires a display pane")
  f.layout:destroy()

  local code_layout = devon.layout.new({
    panes = { { name = "code", role = "code", bufnr = code, attachment = "lent_display" } },
  })
  assert(code_layout:open())
  expect_error("code role takeover", function()
    code_layout:pane("code"):_takeover(function()
      error("factory called")
    end)
  end, "requires a display pane")
  code_layout:destroy()
end

function cases.layout_takeover_close_and_hide()
  for _, change in ipairs({ "close", "hide", "external" }) do
    local f = takeover_fixture("float", "single")
    local view = pane_view(f.winid, 22, 17)
    local lease = start_takeover(f)
    if change == "close" then
      f.layout:close()
    elseif change == "hide" then
      assert(f.layout:switch_pane("detail"))
      expect(
        f.layout:winid("detail"),
        api.nvim_get_current_win(),
        "hide completes the focus change"
      )
    else
      api.nvim_win_close(f.winid, true)
      scheduled_checkpoint()
    end
    expect(nil, f.pane:winid(), "closed or hidden pane has no visible winid")
    expect(f.original, f.pane:bufnr(), "invalidation retains original buffer configuration")
    expect(1, f.lost, "layout change invalidates the lease exactly once")
    expect(false, lease:release(), "invalidated lease records loss")
    expect(false, api.nvim_buf_is_valid(f.temp), "layout change destroys temporary scratch")
    expect(nil, f.state.views[f.temp], "layout drops the temporary buffer's cached view")
    if change == "hide" then
      assert(f.layout:switch_pane("primary"))
    else
      assert(f.layout:open())
    end
    expect(f.original, api.nvim_win_get_buf(f.pane:winid()), "reopen shows original display buffer")
    expect(view, pane_view(f.pane:winid()), "reopen restores the pre-takeover view")
    assert(rawequal(f.widget, f.state.widget), "reopen keeps original widget")
    expect(1, mapping(f.original, "q").buffer, "reopen restores layout close mapping")
    f.layout:destroy()
    expect(1, f.calls.destroyed, "destroy disposes the original widget once")
  end
end

function cases.layout_takeover_refusal_rolls_back_the_original()
  for _, throws in ipairs({ false, true }) do
    local f = takeover_fixture("split")
    local view = pane_view(f.winid, 22, 19)
    local err = {}
    with_replacement(f.state.win, "set_buf", function()
      return function()
        pane_view(f.winid, 5, 2)
        if throws then
          error(err, 0)
        end
        return false
      end
    end, function()
      local ok, failure = pcall(start_takeover, f)
      assert(not ok, "refused swap raises from takeover")
      if throws then
        assert(rawequal(err, failure), "throwing swap propagates the original error")
      end
      expect(nil, f.state.lease, "rollback clears the lease")
      expect("lent_display", f.state.attachment, "rollback restores the original attachment")
      assert(rawequal(f.widget, f.state.widget), "rollback remounts the original widget")
      expect(2, #f.calls.contexts, "rollback reattaches exactly once")
      expect(view, pane_view(f.winid), "rollback restores the original view")
      expect(1, mapping(f.original, "q").buffer, "rollback restores layout close keys")
      expect(1, mapping(f.original, "zX").buffer, "rollback restores pane actions")
      expect(false, api.nvim_buf_is_valid(f.temp), "rollback deletes the temporary buffer")
      expect(0, f.lost, "successful rollback does not report loss")
    end)
    f.layout:destroy()
  end
end

function cases.layout_release_verifies_original_after_a_swap_error()
  local f = takeover_fixture("float")
  local view = pane_view(f.winid, 19, 14)
  local lease = start_takeover(f)
  with_replacement(f.state.win, "set_buf", function(set_buf)
    return function(self, bufnr, opts)
      assert(set_buf(self, bufnr, opts))
      error("swap reported an error after publishing the original binding")
    end
  end, function()
    expect(true, lease:release(), "release uses the verified original despite the swap error")
  end)
  expect(view, pane_view(f.winid), "verified restoration recovers the original view")
  expect(2, #f.calls.contexts, "verified restoration attaches the widget once")
  expect(0, f.lost, "verified restoration does not report loss")
  expect(false, api.nvim_buf_is_valid(f.temp), "verified restoration disposes the scratch")
  f.layout:destroy()
end

function cases.layout_takeover_same_buffer_readonly_or_foreign_writer()
  for _, releasing in ipairs({ false, true }) do
    for _, rival in ipairs({ "readonly", "writer", "same_namespace" }) do
      local f = takeover_fixture("float")
      pane_view(f.winid, 24, 20)
      local previous = devon.buf.record(f.original).writer_token
      local lease = releasing and start_takeover(f)
      local view, token, ns, mode
      local function successor()
        successor_actions(f.original)
        view = pane_view(f.winid, 13, 10)
        mode = rival == "readonly" and "borrowed_readonly" or "lent_display"
        ns = rival == "same_namespace" and f.ns or api.nvim_create_namespace("")
        token = devon.buf.attach(f.original, mode, { ns = ns })
        if rival == "same_namespace" then
          local equality = {
            __eq = function()
              return true
            end,
          }
          setmetatable(previous, equality)
          setmetatable(token, equality)
          f.widget._can_attach = function()
            return true, previous
          end
        end
      end
      if releasing then
        api.nvim_create_autocmd(
          "BufEnter",
          { buffer = f.original, once = true, callback = successor }
        )
        expect(false, lease:release(), "release refuses the incoming read-only or competing grant")
        expect(false, lease:release(), "repeat release keeps its loss result")
      else
        with_replacement(f.state.win, "set_buf", function()
          return function()
            successor()
            return false
          end
        end, function()
          expect_error("takeover refusal with successor", function()
            start_takeover(f)
          end, "could not take over")
        end)
      end
      scheduled_checkpoint()
      expect_takeover_loss(f)
      expect_successor(f, f.original, view, mode == "lent_display" and token or nil, mode)
      if rival == "readonly" then
        assert(devon.buf.record(f.original).borrow_tokens[token], "read-only grant survives")
      else
        devon.render.apply(f.original, ns, { lines = { { text = "foreign writer", spans = {} } } })
        expect("foreign writer", lines(f.original)[1], "foreign writer still has write access")
      end
      f.layout:destroy()
      expect(1, f.calls.destroyed, "the lost widget is eventually destroyed once")
      local record = devon.buf.record(f.original)
      if rival == "readonly" then
        assert(record.borrow_tokens[token], "destroy preserves the foreign read-only grant")
      else
        assert(rawequal(token, record.writer_token), "destroy preserves the foreign writer grant")
      end
      devon.buf.detach(f.original, token)
    end
  end
end

function cases.layout_takeover_release_reuses_live_grants()
  for _, kind in ipairs({ "shared", "empty" }) do
    local f = takeover_fixture("float", kind)
    local token = kind == "shared" and devon.buf.record(f.original).writer_token
      or devon.buf.attach(f.original, "lent_display", { ns = f.ns })
    local other = f.layout:winid("detail")
    local other_view = other and pane_view(other, 26, 22)
    local lease = start_takeover(f)
    assert(
      rawequal(token, devon.buf.record(f.original).writer_token),
      "suspension preserves live grant"
    )
    expect(true, lease:release(), "release succeeds with compatible or widget-free binding")
    assert(
      rawequal(token, devon.buf.record(f.original).writer_token),
      "release preserves live grant"
    )
    if other then
      expect(other_view, pane_view(other), "release leaves the other window's view alone")
      expect(other, f.calls.contexts[2].winid, "the other context was not detached and replaced")
      assert(rawequal(f.calls.contexts[1], f.calls.detached[1]))
      expect(3, #f.calls.contexts, "only the leased pane gets a fresh context")
    end
    f.layout:destroy()
    if kind == "empty" then
      devon.buf.detach(f.original, token)
    else
      expect(1, f.calls.destroyed, "the shared widget is destroyed once")
    end
  end
end

function cases.layout_takeover_rechecks_writer_after_callbacks()
  for _, stage in ipairs({ "rollback", "release" }) do
    for _, callback in ipairs({
      { event = "attach" },
      { event = "rebind" },
      { event = "attach", custom_writer = true },
      { event = "before_dispose_registration", custom_writer = true },
      { event = "before_dispose_registration", custom_writer = true, skip_writer = true },
      { event = "rebind", custom_writer = true },
    }) do
      local compete
      local f = takeover_fixture("float", nil, function(name, winid)
        if name == "primary" and compete and callback.event == "rebind" then
          compete(winid)
        end
      end)
      local other = api.nvim_open_win(f.original, false, { win = f.host, split = "right" })
      local successor = devon.table.new({
        bufnr = f.original,
        columns = { { id = "label", title = "Label" } },
        show_header = false,
      })
      if callback.custom_writer then
        f.widget._can_attach = nil
        f.widget.skip_writer = callback.skip_writer
        successor.ns = f.ns
      end
      local rows = {}
      for row, content in ipairs(lines(f.original)) do
        rows[row] = { id = tostring(row), cells = { label = content } }
      end
      successor:render(rows)
      api.nvim_set_current_win(f.winid)
      pane_view(f.winid, 18, 15)
      local writer, pane_after, other_after
      compete = function(winid)
        expect(f.winid, winid, "callback runs for the restoring window")
        local record = devon.buf.record(f.original)
        local partial = record and record.writer_token
        if callback.skip_writer then
          expect(nil, partial, "custom widget leaves the writer slot free")
        else
          devon.buf.detach(f.original, assert(partial))
        end
        successor:mount(other)
        writer = assert(devon.buf.record(f.original).writer_token)
        assert(not rawequal(partial, writer), "successor acquires a new grant")
        pane_after = pane_view(f.winid, 9, 6)
        other_after = pane_view(other, 24, 20)
        local callback = mapping(f.original, "zX").callback
        if callback then
          callback()
        end
      end
      if callback.event == "attach" then
        f.widget.on_attach = function(ctx)
          compete(ctx.winid)
        end
      elseif callback.event == "before_dispose_registration" then
        f.widget.before_dispose_registration = function(ctx)
          compete(ctx.winid)
        end
      end

      if stage == "rollback" then
        with_replacement(f.state.win, "set_buf", function()
          return function()
            return false
          end
        end, function()
          expect_error("takeover refusal", function()
            start_takeover(f)
          end, "could not take over")
        end)
      else
        local lease = start_takeover(f)
        expect(false, lease:release(), "reentrant writer replacement makes release fail")
        expect(false, lease:release(), "repeat release keeps the loss result")
      end

      assert(writer and other_after and pane_after, "the callback mounted the competing table")
      expect_takeover_loss(f, 2)
      expect(2, #f.calls.detached, "only the partial context is detached on loss")
      assert(rawequal(f.calls.contexts[2], f.calls.detached[2]))
      expect(0, f.calls.acted, "the old action cannot fire inside a restore callback")
      expect({}, mapping(f.original, "zX"), "the old action stays detached")
      expect({}, mapping(f.original, "q"), "the old close key stays detached")
      expect(pane_after, pane_view(f.winid), "loss leaves the pane's current view alone")
      expect(other_after, pane_view(other), "loss leaves the competing table's view alone")
      f.layout:destroy()
      expect(1, f.calls.destroyed, "layout destroys the detached widget once")
      assert(
        rawequal(writer, devon.buf.record(f.original).writer_token),
        "successor keeps its grant"
      )
      scheduled_checkpoint()
      expect(
        { other_after.lnum, other_after.col },
        api.nvim_win_get_cursor(other),
        "successor cursor survives paint"
      )
      expect(
        tostring(other_after.lnum),
        successor:selection_source().id_at(other_after.lnum),
        "successor paints with its grant"
      )
      successor:destroy()
      api.nvim_win_close(other, true)
      api.nvim_buf_delete(f.original, { force = true })
    end
  end
end

function cases.layout_takeover_rejects_writer_from_user_autocmd()
  for _, stage in ipairs({ "rollback", "release" }) do
    local f = takeover_fixture("float")
    local other = api.nvim_open_win(f.original, false, { win = f.host, split = "right" })
    f.widget._can_attach = nil
    f.widget.skip_writer = true
    api.nvim_set_current_win(f.winid)
    pane_view(f.winid, 18, 15)
    local writer, pane_after, other_after
    api.nvim_create_autocmd("User", {
      pattern = "DevonTakeoverCompetitor",
      once = true,
      callback = function()
        api.nvim_win_call(other, function()
          writer = devon.buf.attach(f.original, "lent_display", { ns = f.ns })
          other_after = pane_view(other, 24, 20)
        end)
        pane_after = pane_view(f.winid, 9, 6)
        local callback = mapping(f.original, "zX").callback
        if callback then
          callback()
        end
      end,
    })
    f.widget.on_attach = function()
      api.nvim_exec_autocmds("User", { pattern = "DevonTakeoverCompetitor" })
    end

    if stage == "rollback" then
      with_replacement(f.state.win, "set_buf", function()
        return function()
          return false
        end
      end, function()
        expect_error("takeover refusal", function()
          start_takeover(f)
        end, "could not take over")
      end)
    else
      local lease = start_takeover(f)
      expect(false, lease:release(), "a User autocmd's writer invalidates release")
      expect(false, lease:release(), "release keeps the loss result")
    end
    assert(writer and other_after and pane_after, "the User consumer acquired its own grant")
    expect_takeover_loss(f, 2)
    expect(2, #f.calls.detached, "loss disposes the partial widget attachment")
    expect(0, f.calls.acted, "the old action cannot run during restoration")
    expect({}, mapping(f.original, "zX"), "the old action stays detached")
    expect({}, mapping(f.original, "q"), "the old close key stays detached")
    expect(pane_after, pane_view(f.winid), "the pane's current view survives")
    expect(other_after, pane_view(other), "the competing consumer's cursor and view survive")
    f.layout:destroy()
    expect(1, f.calls.destroyed, "layout destroys the detached widget once")
    assert(rawequal(writer, devon.buf.record(f.original).writer_token), "the exact grant survives")
    devon.buf.detach(f.original, writer)
    api.nvim_win_close(other, true)
    api.nvim_buf_delete(f.original, { force = true })
  end
end

function cases.layout_takeover_native_redirect_and_close()
  for _, change in ipairs({ "start", "release", "close", "native", "active" }) do
    local f = takeover_fixture("float")
    local successor = code_buffer(row_text(50))
    local ns = api.nvim_create_namespace("")
    local writer = devon.buf.attach(successor, "lent_display", { ns = ns })
    local view
    local function redirect(requested)
      api.nvim_create_autocmd("BufEnter", {
        buffer = requested,
        once = true,
        nested = true,
        callback = function()
          if change == "close" then
            api.nvim_win_close(f.winid, true)
          else
            api.nvim_win_set_buf(f.winid, successor)
            successor_actions(successor)
            view = pane_view(f.winid, 15, 9)
          end
        end,
      })
    end
    if change == "start" or change == "close" then
      local make = f.make_binding
      f.make_binding = function()
        local temp = make()
        redirect(temp)
        return temp
      end
      expect_error("interrupted takeover", function()
        start_takeover(f)
      end, "could not take over")
    else
      local lease = start_takeover(f)
      if change == "release" then
        redirect(f.original)
        expect(false, lease:release(), "swap-back redirect prevents release")
      elseif change == "native" then
        successor_actions(successor)
        vim.wo[f.winid].winfixbuf = false
        api.nvim_win_set_buf(f.winid, successor)
        view = pane_view(f.winid, 15, 9)
      else
        successor_actions(successor)
        assert(f.pane:set_buf(successor, { attachment = "lent_display" }))
        view = pane_view(f.winid, 15, 9)
      end
      expect(false, lease:release(), "losing an active lease is permanent")
      expect(false, lease:is_current(), "a lost lease cannot authorize new work")
    end
    scheduled_checkpoint()
    expect_takeover_loss(f)
    if change == "close" then
      expect(nil, f.pane:winid(), "aborted swap does not recreate a closed pane")
      expect(false, api.nvim_win_is_valid(f.winid), "native window stays closed")
    else
      expect_successor(
        f,
        successor,
        view,
        writer,
        change == "active" and "lent_display" or "borrowed_readonly"
      )
    end
    f.layout:destroy()
    expect(1, f.calls.destroyed, "redirected lease leaves original widget for one destruction")
    devon.buf.detach(successor, writer)
  end
end

function cases.layout_takeover_sibling_closes_during_release()
  local f = takeover_fixture("float", "shared")
  local sibling = f.layout:winid("detail")
  local lease = start_takeover(f)
  api.nvim_create_autocmd("BufEnter", {
    buffer = f.original,
    once = true,
    nested = true,
    callback = function()
      api.nvim_win_close(sibling, true)
    end,
  })
  expect(false, lease:release(), "native sibling closure invalidates the releasing lease")
  expect_takeover_loss(f, 2)
  expect(false, api.nvim_win_is_valid(f.winid), "retired pane closes before release returns")
  f.layout:destroy()
  expect(1, f.calls.destroyed, "shared widget is destroyed once")
end

function cases.layout_takeover_partial_restore_preserves_successor_on_error()
  local f = takeover_fixture("split")
  local successor = code_buffer(row_text(50))
  local writer = devon.buf.attach(successor, "lent_display", { ns = api.nvim_create_namespace("") })
  local view, next_lease
  local loss_error = {}
  local lease = start_takeover(f, function()
    expect_successor(f, successor, view, writer, "lent_display")
    next_lease = f.pane:_takeover(f.make_binding)
    error(loss_error, 0)
  end)
  f.widget.on_attach = function()
    assert(f.pane:set_buf(successor, { attachment = "lent_display" }))
    successor_actions(successor)
    view = pane_view(f.winid, 18, 12)
    error("partial widget attach")
  end
  local ok, err = pcall(lease.release, lease)
  assert(not ok and rawequal(err, loss_error), "the loss callback propagates its original error")
  assert(
    next_lease and not rawequal(lease.lease_id, next_lease.lease_id),
    "successor owns new lease"
  )
  assert(rawequal(next_lease, f.state.lease), "old cleanup leaves the successor lease active")
  expect(false, lease:release(), "stale release stays settled")
  assert(rawequal(next_lease, f.state.lease), "stale release cannot clear the successor lease")
  expect(true, next_lease:release(), "successor lease can restore its own binding")
  expect_takeover_loss(f, 2)
  expect_successor(f, successor, view, writer, "lent_display")
  assert(
    rawequal(f.calls.contexts[2], f.calls.detached[2]),
    "failure detaches only its partial context"
  )
  f.layout:destroy()
  expect(1, f.calls.destroyed, "the partially restored widget is destroyed once")
  devon.buf.detach(successor, writer)
end

function cases.follow_mapping_conflict()
  local ui = require("devon")
  local rows = ui.tree.new()
  rows:render({ { id = "x", label = "X" } })
  local pair = ui.layout.new({
    orientation = "horizontal",
    panes = { { name = "items", widget = rows }, { name = "detail" } },
  })
  assert(pair:open())
  local source = rows:selection_source()
  assert(vim.wait(500, function()
    return source.snapshot()
  end))
  local follow = ui.preview.follow
  local blocker = ui.actions.attach(
    rows.bound_bufnr,
    { { key = "<C-u>", run = function() end } },
    { winid = pair:winid("items"), help_key = false }
  )
  local target = pair:pane("detail")
  assert(not pcall(follow, source, target, function() end))
  assert(vim.fn.maparg("<C-d>", "n") == "")
  blocker.detach()
  local controller = follow(source, target, function()
    return { lines = { "ok" } }
  end)
  vim.keymap.set("n", "<C-u>", "gg", { buffer = rows.bound_bufnr })
  controller:destroy()
  assert(vim.fn.maparg("<C-u>", "n") == "gg")
  pair:destroy()
end

function cases.external_winclosed_restores_focus_before_callback()
  for _, mode in ipairs(modes) do
    for _, route in ipairs({ "restore", "background", "winclosed", "winenter" }) do
      local origin = new_grid(120, 40)
      local fallback = api.nvim_open_win(0, false, { win = origin, split = "right" })
      local chosen = api.nvim_open_win(0, false, { win = origin, split = "below" })
      local modal, chained, native
      local callback_count = 0
      modal = devon.win.new(mode, {
        role = "confirm",
        win = fallback,
        position = "below",
        width = 40,
        height = 6,
        enter = false,
        on_close = function()
          callback_count = callback_count + 1
          expect(false, api.nvim_win_is_valid(native), "on_close runs after native teardown")
          expect(
            route == "restore" and origin or chosen,
            api.nvim_get_current_win(),
            "focus before on_close"
          )
          chained = devon.win.new("float", { role = "prompt", width = 36, height = 1 })
          assert(chained:open())
        end,
      })
      native = assert(modal:open())
      api.nvim_set_current_win(route == "background" and chosen or fallback)
      if route ~= "background" then
        assert(modal:focus())
      end
      if route == "winclosed" then
        api.nvim_create_autocmd("WinClosed", {
          pattern = tostring(native),
          once = true,
          callback = function()
            api.nvim_set_current_win(chosen)
          end,
        })
      elseif route == "winenter" then
        api.nvim_create_autocmd("WinEnter", {
          once = true,
          callback = function()
            api.nvim_set_current_win(chosen)
          end,
        })
      end
      api.nvim_win_close(native, true)
      scheduled_checkpoint()
      expect(1, callback_count, "on_close runs once")
      expect(chained:winid(), api.nvim_get_current_win(), "the chained modal retains focus")
      chained:destroy()
      modal:destroy()
    end
  end
end

dofile(vim.fs.dirname(fn.fnamemodify(arg[0], ":p")) .. "/helpers/zoom.lua").cases(
  cases,
  new_grid,
  vim_resized,
  expect
)

if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
  vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
  vim.o.equalalways = false
  vim.v.errmsg = ""
  devon = require("devon")
  assert(cases[arg[1]], "unknown contract case " .. arg[1])()
  scheduled_checkpoint()
  return
end

local script = fn.fnamemodify(arg[0], ":p")
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
-- Each contract already owns its editor, topology and mappings. Overlap
-- attached-input waits without changing any timeout or the reporting order.
-- Reuse any free slot. Waiting in launch order leaves two slots idle
-- whenever the first child is still waiting for attached input.
local running, results = 0, {}
local function wait_below(limit)
  assert(
    vim.wait(11000, function()
      return running < limit
    end, 5),
    "layout child did not exit after its deadline"
  )
end
for _, name in ipairs(names) do
  if running == 3 then
    wait_below(3)
  end
  running = running + 1
  vim.system({
    vim.v.progpath,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-n",
    "--noplugin",
    "-l",
    script,
    name,
    vim.o.runtimepath,
  }, { text = true, timeout = 10000 }, function(result)
    results[name] = result
    running = running - 1
  end)
end
wait_below(1)
for _, name in ipairs(names) do
  local result = assert(results[name], name)
  if result.code ~= 0 or result.signal ~= 0 then
    failures[#failures + 1] = ("%s (exit %d, signal %d)\n%s%s"):format(
      name,
      result.code,
      result.signal,
      result.stdout or "",
      result.stderr or ""
    )
  end
end
assert(#failures == 0, "\n" .. table.concat(failures, "\n"))
