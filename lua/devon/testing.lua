local api = vim.api
local testing = {}
local default_timeout_ms = 50

local function drain_scheduled(timeout_ms)
  local check = assert(vim.uv.new_check())
  local ok, err = pcall(function()
    local deadline = vim.uv.hrtime() + (timeout_ms or default_timeout_ms) * 1e6
    for _ = 1, 2 do
      local done = false
      -- The check runs after the idle callbacks that unblock coalesced work.
      assert(check:start(function()
        check:stop()
        vim.schedule(function()
          done = true
        end)
      end))
      local remaining_ms = math.max(0, math.ceil((deadline - vim.uv.hrtime()) / 1e6))
      assert(
        vim.wait(remaining_ms, function()
          return done
        end, 1),
        "timed out draining scheduled work"
      )
    end
  end)
  check:close()
  if not ok then
    error(err, 0)
  end
end

local function validate_positive_integer(name, value)
  vim.validate(name, value, function(n)
    return type(n) == "number" and n > 0 and n % 1 == 0
  end, "positive integer")
end

local function checked_buffer(bufnr)
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  validate_positive_integer("bufnr", bufnr)
  assert(api.nvim_buf_is_valid(bufnr), "invalid buffer: " .. bufnr)
  return bufnr
end

---@param opts? { cells?: boolean, timeout_ms?: integer }
---@return { lines: string[], width: integer, height: integer, cells?: string[][] }
function testing.grid(opts)
  opts = opts or {}
  drain_scheduled(opts.timeout_ms)
  -- Headless float geometry and titles settle on the second redraw.
  vim.cmd("redraw!")
  vim.cmd("redraw!")

  local width, height = vim.o.columns, vim.o.lines
  local lines = {}
  local cells = opts.cells == true and {} or nil
  for row = 1, height do
    local line = {}
    for col = 1, width do
      line[col] = vim.fn.screenstring(row, col)
    end
    lines[row] = table.concat(line)
    if cells then
      cells[row] = line
    end
  end
  return { lines = lines, width = width, height = height, cells = cells }
end

---@param bufnr integer
---@return string[]
function testing.buffer_lines(bufnr)
  return api.nvim_buf_get_lines(checked_buffer(bufnr), 0, -1, false)
end

---@param bufnr integer
---@param ns integer
---@return { row: integer, start_col: integer, end_col?: integer, hl_group?: string, priority?: integer }[]
function testing.extmarks(bufnr, ns)
  bufnr = checked_buffer(bufnr)
  validate_positive_integer("ns", ns)
  local marks = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })) do
    local detail = mark[4]
    marks[#marks + 1] = {
      row = mark[2],
      start_col = mark[3],
      end_col = detail.end_col,
      hl_group = detail.hl_group, -- Neovim reports the last group of a highlight stack.
      priority = detail.priority,
    }
  end
  table.sort(marks, function(a, b)
    if a.row ~= b.row then
      return a.row < b.row
    end
    if a.start_col ~= b.start_col then
      return a.start_col < b.start_col
    end
    local end_a, end_b = a.end_col or -1, b.end_col or -1
    if end_a ~= end_b then
      return end_a < end_b
    end
    local priority_a, priority_b = a.priority or -1, b.priority or -1
    if priority_a ~= priority_b then
      return priority_a < priority_b
    end
    if (a.hl_group == nil) ~= (b.hl_group == nil) then
      return a.hl_group == nil
    end
    return (a.hl_group or "") < (b.hl_group or "")
  end)
  return marks
end

---@param prefix? string
---@return table<string, boolean>
function testing.count_hl_groups(prefix)
  local prefix_lower = (prefix or "Devon"):lower()
  local defined = {}
  for name in pairs(api.nvim_get_hl(0, { link = true, create = false })) do
    defined[name:lower()] = true
  end
  local groups = {}
  for _, name in ipairs(vim.fn.getcompletion("", "highlight")) do
    local lower = name:lower()
    if lower:sub(1, #prefix_lower) == prefix_lower and defined[lower] then
      groups[name] = true
    end
  end
  return groups
end

---@param opts? vim.api.keyset.get_autocmds
---@return integer
function testing.count_autocmds(opts)
  return #api.nvim_get_autocmds(opts or {})
end

---@param cols integer
---@param lines integer
---@param fn function
---@param opts? { notify?: boolean }
---@return any ...
function testing.with_size(cols, lines, fn, opts)
  validate_positive_integer("cols", cols)
  validate_positive_integer("lines", lines)
  vim.validate("fn", fn, "function")
  local orig_cols, orig_lines = vim.o.columns, vim.o.lines
  local per_tab = api.nvim_get_option_info2("cmdheight", {}).scope == "tab"
  local notify = opts == nil or opts.notify ~= false
  local function height(tab)
    if per_tab then
      return api.nvim_get_option_value("cmdheight", { tab = tab })
    end
    return vim.o.cmdheight
  end

  -- A small screen can clamp every tab, including hidden ones. Older
  -- versions expose only the current page's effective option reliably.
  local pages = {}
  local tabs = per_tab and api.nvim_list_tabpages() or { api.nvim_get_current_tabpage() }
  for _, tab in ipairs(tabs) do
    pages[tab] = { original = height(tab) }
  end

  local function resize(width, rows)
    -- A native event between these assignments exposes a half-applied size.
    vim.cmd(("noautocmd set columns=%d lines=%d"):format(width, rows))
    assert(vim.o.columns == width and vim.o.lines == rows, "requested screen size unavailable")
  end
  local function resized()
    if notify then
      vim.cmd("doautocmd <nomodeline> VimResized")
      drain_scheduled()
    end
  end

  -- Each level observes explicit same-value writes, including in inner callbacks.
  -- The helper's own adjustments never emit OptionSet.
  local watcher = api.nvim_create_autocmd("OptionSet", {
    pattern = "cmdheight",
    callback = function()
      local page = pages[api.nvim_get_current_tabpage()]
      if page then
        page.written = true
      end
    end,
  })
  local function restore(ok, ...)
    local removed, remove_err = pcall(api.nvim_del_autocmd, watcher)
    local restored, err = pcall(function()
      local current = api.nvim_get_current_tabpage()
      for tab, page in pairs(pages) do
        if tab == current or (per_tab and api.nvim_tabpage_is_valid(tab)) then
          local live = height(tab)
          if page.clamped and (page.written or live ~= page.clamped) then
            page.target = live
          else
            page.target = page.original
          end
        end
      end
      resize(orig_cols, orig_lines)
      for tab, page in pairs(pages) do
        if page.target and height(tab) ~= page.target then
          if tab == current then
            vim.cmd("noautocmd set cmdheight=" .. page.target)
          else
            -- A background win_call can still have the old, clamped frame.
            api.nvim_set_option_value("cmdheight", page.target, { tab = tab })
          end
        end
      end
      resized()
    end)
    if not ok then
      error((...), 0)
    end
    if not removed then
      error(remove_err, 0)
    end
    if not restored then
      error(err, 0)
    end
    return ...
  end

  return restore(pcall(function()
    resize(cols, lines)
    for tab, page in pairs(pages) do
      page.clamped = height(tab)
    end
    resized()
    return fn()
  end))
end

---@param fn fun()
---@param opts? { drain?: boolean, timeout_ms?: integer }
function testing.run_fast_event(fn, opts)
  vim.validate("fn", fn, "function")
  opts = opts or {}
  local timeout_ms = opts.timeout_ms or default_timeout_ms
  local done = false
  local callback_ok, callback_err
  local handle
  handle = assert(vim.uv.new_async(function()
    if not handle:is_closing() then
      handle:close()
    end
    callback_ok, callback_err = pcall(fn)
    done = true
  end))

  local ok, err = pcall(function()
    assert(handle:send())
    -- A fast-only wait leaves scheduled callbacks queued for the optional drain.
    vim.wait(timeout_ms, function()
      return done
    end, 1, true)
    assert(done, "timed out waiting for a fast event")
    if opts.drain ~= false then
      drain_scheduled(timeout_ms)
    end
  end)
  if not handle:is_closing() then
    handle:close()
  end
  if done and not callback_ok then
    error(callback_err, 0)
  end
  if not ok then
    error(err, 0)
  end
end

return testing
