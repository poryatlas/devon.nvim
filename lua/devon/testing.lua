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

  -- 0.12 reports the foreground height even inside a background win_call.
  -- Visit the original pages silently in an initialized editor. Lua script
  -- mode has no initialized tab sizes and switching would change them.
  local tabs, pages = api.nvim_list_tabpages(), {}
  local script = #api.nvim_list_uis() == 0 and vim.tbl_contains(vim.v.argv, "-l")
  local visit = not per_tab and not script
  if not per_tab and script then
    tabs = { api.nvim_get_current_tabpage() }
  end
  local function each_page(visit_page)
    local current, previous = api.nvim_get_current_tabpage(), vim.fn.tabpagenr("#")
    local switched = false
    local function select_tab(tab)
      if visit and tab ~= api.nvim_get_current_tabpage() then
        vim.cmd("noautocmd tabnext " .. api.nvim_tabpage_get_number(tab))
        switched = true
      end
    end
    local ok, err = pcall(function()
      for _, tab in ipairs(tabs) do
        if api.nvim_tabpage_is_valid(tab) and (visit or per_tab or tab == current) then
          select_tab(tab)
          visit_page(tab, pages[tab])
        end
      end
    end)
    if switched then
      if previous > 0 then
        vim.cmd("noautocmd tabnext " .. previous)
      end
      select_tab(current)
    end
    if not ok then
      error(err, 0)
    end
  end
  local entered, foreground_height = api.nvim_get_current_tabpage(), vim.o.cmdheight
  local previous = tabs[vim.fn.tabpagenr("#")]
  each_page(function(tab)
    pages[tab] = { original = height(tab) }
  end)
  -- In a borrowed 0.12 context the first reading can belong to another
  -- page. Only the round trip above has loaded the entered page's value.
  -- Equal heights hide the switch. In a win_call the alternate tab can
  -- still name the entered tab, which cannot be the actual foreground.
  local borrowed = visit
    and (
      vim.o.cmdheight ~= foreground_height
      or (previous == entered and not require("devon.style")._can_sample_height())
    )
  if borrowed then
    pages[entered].original = vim.o.cmdheight
  end
  local function restore_foreground()
    if not borrowed or api.nvim_get_current_tabpage() ~= entered then
      return
    end
    -- win_call restores the window, but leaves the shared option loaded.
    -- Reload the original height without writing it to the borrowed page.
    for _, tab in ipairs(tabs) do
      if
        tab ~= entered
        and api.nvim_tabpage_is_valid(tab)
        and pages[tab].original == foreground_height
      then
        api.nvim_win_call(0, function()
          if previous and api.nvim_tabpage_is_valid(previous) then
            vim.cmd("noautocmd tabnext " .. api.nvim_tabpage_get_number(previous))
          end
          vim.cmd("noautocmd tabnext " .. api.nvim_tabpage_get_number(tab))
        end)
        break
      end
    end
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
  local leaving
  local watcher = api.nvim_create_autocmd({ "TabLeave", "WinEnter", "OptionSet" }, {
    callback = function(ev)
      local current = api.nvim_get_current_tabpage()
      if ev.event == "TabLeave" then
        leaving = current
      elseif ev.event == "WinEnter" then
        leaving = nil
      elseif ev.match == "cmdheight" then
        -- A tab switch can itself emit OptionSet before WinEnter.
        local switch = leaving and leaving ~= current and vim.v.option_old ~= vim.v.option_new
        if pages[current] and not switch then
          pages[current].written = true
        end
      end
    end,
  })
  local function restore(ok, ...)
    local removed, remove_err = pcall(api.nvim_del_autocmd, watcher)
    local restored, err = pcall(function()
      each_page(function(tab, page)
        local live = height(tab)
        if page.clamped and (page.written or live ~= page.clamped) then
          page.target = live
        else
          page.target = page.original
        end
      end)
      resize(orig_cols, orig_lines)
      each_page(function(tab, page)
        if height(tab) ~= page.target then
          if tab == api.nvim_get_current_tabpage() then
            vim.cmd("noautocmd set cmdheight=" .. page.target)
          else
            api.nvim_set_option_value("cmdheight", page.target, { tab = tab })
          end
        end
      end)
      resized()
    end)
    local reloaded, reload_err = pcall(restore_foreground)
    if not ok then
      error((...), 0)
    end
    if not removed then
      error(remove_err, 0)
    end
    if not restored then
      error(err, 0)
    end
    if not reloaded then
      error(reload_err, 0)
    end
    return ...
  end

  return restore(pcall(function()
    resize(cols, lines)
    each_page(function(tab, page)
      page.clamped = height(tab)
    end)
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
