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

-- 0.12 has no setter for an absent alternate tab. A silent round trip
-- through a second view of the same buffer, closing only that new tab,
-- lets Neovim invalidate # without creating a buffer or firing events.
local function clear_alternate()
  if vim.fn.tabpagenr("#") == 0 then
    return
  end
  local current, before = api.nvim_get_current_tabpage(), api.nvim_list_tabpages()
  local height, rows = vim.o.cmdheight, vim.o.lines
  -- Reserve room for the smallest window, tabline, winbar and statusline.
  local small = rows <= height + math.max(1, vim.o.winminheight) + 3
  if small then
    vim.cmd("noautocmd set " .. (height > 0 and "cmdheight=0" or "lines=" .. (rows + 1)))
  end
  local ok, err = pcall(vim.cmd, "noautocmd keepalt tab split")
  -- Even E36 can occur after the temporary tab has been allocated.
  local temporary = api.nvim_get_current_tabpage()
  if not vim.tbl_contains(before, temporary) then
    vim.cmd("noautocmd tabnext " .. api.nvim_tabpage_get_number(current))
    vim.cmd("noautocmd tabclose " .. api.nvim_tabpage_get_number(temporary))
  end
  if small then
    vim.cmd("noautocmd set " .. (height > 0 and "cmdheight=" .. height or "lines=" .. rows))
  end
  if not ok then
    error(err, 0)
  end
end

local function select_page(tab)
  vim.cmd("noautocmd tabnext " .. api.nvim_tabpage_get_number(tab))
end

-- Inside win_call the alternate tab can name the current page itself.
-- Preserve that history as well as the live option loaded by a round trip.
local function reload_page(current, previous)
  local tabs = api.nvim_list_tabpages()
  if #tabs < 2 then
    return
  end
  local other = previous and previous ~= current and previous
    or (current == tabs[1] and tabs[2] or tabs[1])
  select_page(other)
  select_page(current)
  if not previous then
    clear_alternate()
  elseif previous == current then
    local live = vim.o.cmdheight
    api.nvim_win_call(0, function()
      select_page(other)
    end)
    vim.cmd("noautocmd set cmdheight=" .. live)
  end
end

-- In 0.12 win_call changes the current tab pointer but not the shared
-- cmdheight. Equal heights can make a cross-tab call indistinguishable
-- from a same-tab call. Only the caller's real tab resolves that ambiguity.
-- Observe the return before its first API read, including on a thrown error.
local function reload_after_call(thread)
  local call_depth = require("devon.style")._win_call_thread
  local hook, mask, count = debug.gethook()
  if hook and type(hook) ~= "function" then
    return -- Never replace an external debugger's native hook.
  end
  local depth
  debug.sethook(function(event, line)
    -- A new win_call can itself be the next API call. Ignore the hook
    -- and, on entry, the callee whose body has not yet begun. An uncaught
    -- error in a wrapped coroutine unwinds straight to its caller.
    if
      (coroutine.running() == thread or (thread and coroutine.status(thread) == "dead"))
      and not vim.in_fast_event()
    then
      local remaining = call_depth(event == "call" and 2 or 1)
      if remaining == 0 then
        debug.sethook(hook, mask, count)
      end
      -- A command wrapper may read the option before it returns. Reload
      -- the actual page on the way out of each original call, ignoring
      -- later calls the host makes while unwinding.
      if remaining == 0 or (depth and remaining < depth) then
        reload_page(api.nvim_get_current_tabpage(), api.nvim_list_tabpages()[vim.fn.tabpagenr("#")])
      end
      depth = math.min(depth or remaining, remaining)
    end
    if hook and (event == "count" or mask:find(event:sub(1, 1), 1, true)) then
      return hook(event, line)
    end
  end, "cr" .. mask, count)
end

-- A top-level :lua command need not return to Lua. When the pre-call
-- reading belonged to another tab, reload it through a matching page
-- without overwriting a restore listener's newer choice.
local function restore_command_height(entered, initial, pages, alternate)
  local returned = api.nvim_get_current_tabpage()
  if returned == entered and (pages[entered].original ~= initial or entered == alternate) then
    for tab, page in pairs(pages) do
      if tab ~= alternate and page.original == initial and api.nvim_tabpage_is_valid(tab) then
        local previous = api.nvim_list_tabpages()[vim.fn.tabpagenr("#")]
        api.nvim_win_call(api.nvim_tabpage_get_win(tab), function()
          reload_page(tab, previous)
        end)
        break
      end
    end
  end
  -- Equal heights can diverge during the callback. Only after the Ex
  -- command returns can we identify the caller without guessing its tab.
  local final = vim.o.cmdheight
  vim.schedule(function()
    local current = api.nvim_get_current_tabpage()
    if
      current ~= returned
      and vim.o.cmdheight == final
      and require("devon.style")._mismatched_height()
    then
      reload_page(current, api.nvim_list_tabpages()[vim.fn.tabpagenr("#")])
    end
  end)
end

local function save_frame(win)
  return api.nvim_win_call(win, function()
    return {
      size = { api.nvim_win_get_height(win), api.nvim_win_get_width(win) },
      buf = api.nvim_win_get_buf(win),
      tick = api.nvim_buf_get_changedtick(0),
      view = vim.fn.winsaveview(),
    }
  end)
end

-- A native round trip can leave ordinary splits compressed and
-- scroll each reader independently, even on the current tab.
local function save_frames(tab)
  local layout = vim.fn.winlayout(api.nvim_tabpage_get_number(tab))
  local frames = { layout = layout, views = {}, positions = {} }
  local function collect(node)
    if node[1] == "leaf" then
      local win = node[2]
      frames.positions[win] = api.nvim_win_get_position(win)
      frames.views[win] = save_frame(win)
    else
      for _, child in ipairs(node[2]) do
        collect(child)
      end
    end
  end
  -- A cross-tab win_call can change the tab's remembered active window.
  -- Anchor the entire traversal on that window and visit leaves inside it.
  api.nvim_win_call(api.nvim_tabpage_get_win(tab), function()
    frames.active = api.nvim_get_current_win()
    frames.command = vim.fn.winrestcmd()
    collect(layout)
  end)
  return frames
end

-- A non-nested callback can hide both WinEnter events. A narrow split
-- may grow on entry, then shrink again when focus returns to its peer.
local function focus_growth(before, after, axis, goal, minimum)
  local short, peers_at_min = false, true
  for win, prior in pairs(before.views) do
    local size = after.views[win].size[axis]
    if prior.size[axis] < goal then
      short = true
      if size == goal then
        return true
      end
    end
    if win ~= after.active and size > minimum then
      peers_at_min = false
    end
  end
  -- A divider and the other splits' minima can cap the active window.
  local selected = after.views[after.active]
  local size = selected and selected.size[axis]
  return short
    and size
    and size ~= before.views[after.active].size[axis]
    and (size == goal or (size < goal and peers_at_min))
end

-- In a plain viewport, growing can reveal earlier lines and shrinking
-- can hide them. Be conservative about folds and reflow.
local function height_scroll(win, previous, current)
  local delta = current.size[1] - previous.size[1]
  if delta == 0 then
    return false
  end
  local before, after = previous.view, current.view
  local revealed = before.topline - after.topline
  local first, last = math.min(before.topline, after.topline), after.lnum
  if
    (revealed >= math.min(0, delta) and revealed <= math.max(0, delta))
    or previous.buf ~= current.buf
    or previous.tick ~= current.tick
    or before.skipcol ~= 0
    or after.skipcol ~= 0
    or last < first
    or last - first >= math.max(previous.size[1], current.size[1])
  then
    return true
  end
  -- With scrolloff, classify a scroll as intentional only if both views
  -- fit the requested context. Check the lower margin for reflow too.
  local margin = vim.wo[win].scrolloff
  if margin > 0 then
    local function fits(frame)
      local row = frame.view.lnum - frame.view.topline
      return row >= margin and row + margin < frame.size[1]
    end
    last = last + margin
    if not fits(previous) or not fits(current) or last > api.nvim_buf_line_count(current.buf) then
      return true
    end
  end
  local height = api.nvim_win_text_height(win, { start_row = first - 1, end_row = last - 1 })
  return height.all ~= last - first + 1 or height.fill ~= 0
end

local function observe_height_view(win, saved, frame)
  local previous = frame.height_sample or frame
  if not saved or api.nvim_win_get_height(win) == previous.size[1] then
    return
  end
  local current = save_frame(win)
  if current.buf ~= saved.buf or current.tick ~= saved.tick then
    return
  end
  local before, after = previous.view, current.view
  if
    before.lnum ~= after.lnum
    or before.col ~= after.col
    or before.leftcol ~= after.leftcol
    or not height_scroll(win, previous, current)
  then
    saved.view = after
  end
  frame.height_sample = current
end

-- OptionSet sees the frames after Neovim resizes them. If the bottom split
-- is at its minimum, changing the command height can move the divider above it.
local function observe_height_change(tab, frames, temporary, available_delta)
  local minimum, maximum = math.min(0, available_delta), math.max(0, available_delta)
  local cursor = vim.o.splitkeep == "cursor"
  for win, frame in pairs(temporary.views) do
    if api.nvim_win_is_valid(win) and api.nvim_win_get_tabpage(win) == tab then
      local row = api.nvim_win_get_position(win)[1]
      local shift = row - (frame.observed_row or temporary.positions[win][1])
      if shift >= minimum and shift <= maximum then
        frame.height_shift = (frame.height_shift or 0) + shift
      end
      frame.observed_row = row
      if cursor then
        observe_height_view(win, frames.views[win], frame)
      end
    end
  end
end

-- A callback may change a divider or scroll without moving the cursor.
-- Preserve changes made after Neovim first clamped each temporary view.
local function keep_frame_changes(tab, frames, temporary)
  local live = save_frames(tab)
  if not vim.deep_equal(temporary.layout, live.layout) then
    return
  end
  -- A command-height write can grow the last row without moving a divider.
  local rows, cols = false, false
  for win, pos in pairs(temporary.positions) do
    local height_shift = temporary.views[win].height_shift or 0
    rows = rows or pos[1] + height_shift ~= live.positions[win][1]
    cols = cols or pos[2] ~= live.positions[win][2]
  end
  if
    (rows and not focus_growth(temporary, live, 1, vim.o.winheight, vim.o.winminheight))
    or (cols and not focus_growth(temporary, live, 2, vim.o.winwidth, vim.o.winminwidth))
  then
    frames.command = nil
    -- A tab visit can expand the current window again before the resize,
    -- destroying the newly selected divider. Preserve the inactive side.
    if
      tab ~= api.nvim_get_current_tabpage()
      and live.views[live.active]
      and vim.tbl_count(live.views) == 2
    then
      for id, view in pairs(live.views) do
        if id ~= live.active then
          frames.command = ("%s%dresize %d"):format(
            cols and "vert " or "",
            api.nvim_win_get_number(id),
            view.size[cols and 2 or 1]
          )
        end
      end
    end
  end
  for win, saved in pairs(frames.views) do
    local current = live.views[win]
    local frame = temporary.views[win]
    local previous = frame and (frame.height_sample or frame)
    if previous and current and not vim.deep_equal(current.view, previous.view) then
      local shift = live.positions[win][1] - temporary.positions[win][1]
      -- splitkeep may clamp a previously hidden cursor only on first focus.
      local first = previous.view.topline
      local last = first + previous.size[1] - 1
      local clamped = math.max(first, math.min(last, previous.view.lnum))
      local auto_cursor = frames.cursor_can_move
        and clamped ~= previous.view.lnum
        and current.view.lnum == clamped
        and current.view.topline == first
      local auto_scroll = current.view.lnum == previous.view.lnum
        and (
          (vim.o.splitkeep == "screen" and shift ~= 0 and current.view.topline == first + shift)
          or (not rows and vim.o.splitkeep == "cursor" and height_scroll(win, previous, current))
        )
      if not auto_cursor and not auto_scroll then
        saved.view = current.view
      end
    end
  end
end

local function restore_frames(tab, frames, target, foreground)
  if not vim.deep_equal(frames.layout, vim.fn.winlayout(api.nvim_tabpage_get_number(tab))) then
    return
  end
  api.nvim_win_call(api.nvim_tabpage_get_win(tab), function()
    if frames.command and vim.fn.winrestcmd() ~= frames.command then
      -- Equalizing recalculates the available width before replaying ratios.
      vim.cmd("noautocmd keepjumps wincmd =")
      vim.cmd("noautocmd keepjumps " .. frames.command)
    elseif not foreground and vim.o.cmdheight == target then
      return -- Leave an unaffected background page's live views alone.
    end
    if vim.o.cmdheight ~= target then
      vim.cmd("noautocmd set cmdheight=" .. target)
    end
    for win, saved in pairs(frames.views) do
      local pos = api.nvim_win_get_cursor(win)
      if
        api.nvim_win_get_buf(win) == saved.buf
        and api.nvim_buf_get_changedtick(saved.buf) == saved.tick
        and (frames.cursor_can_move or (pos[1] == saved.view.lnum and pos[2] == saved.view.col))
      then
        api.nvim_win_call(win, function()
          vim.fn.winrestview(saved.view)
        end)
      end
    end
  end)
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
  local function each_page(visit_page, reflow_splits)
    local current = api.nvim_get_current_tabpage()
    local previous = api.nvim_list_tabpages()[vim.fn.tabpagenr("#")]
    local switched = false
    local function select_tab(tab)
      -- 0.13 first reflows a background split on tab entry. Do that
      -- before measuring the clamped state and before restoring views.
      local reflow = reflow_splits and pages[tab].reflow and not script
      if (visit or reflow) and tab ~= api.nvim_get_current_tabpage() then
        select_page(tab)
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
      reload_page(current, previous)
    end
    if not ok then
      error(err, 0)
    end
  end
  local entered, initial = api.nvim_get_current_tabpage(), vim.o.cmdheight
  local alternate = tabs[vim.fn.tabpagenr("#")]
  each_page(function(tab)
    pages[tab] = { original = height(tab) }
  end)
  -- In a borrowed 0.12 context the first reading can belong to another
  -- page. Only the round trip above has loaded the entered page's value.
  local in_call, thread, native
  if visit and #tabs > 1 then
    pages[entered].original = vim.o.cmdheight
  end
  if #tabs > 1 then
    -- A temporary switch via an API command can hide win_execute and
    -- equal heights at entry can diverge during the callback.
    in_call, thread, native = require("devon.style")._win_call_thread(nil, visit)
  end
  if cols ~= orig_cols or lines ~= orig_lines then
    for tab, page in pairs(pages) do
      local split = vim.fn.winlayout(api.nvim_tabpage_get_number(tab))[1] ~= "leaf"
      -- Non-default splitkeep may move even a lone window's cursor on resize.
      page.reflow = split or vim.o.splitkeep ~= "cursor"
      if in_call or page.reflow then
        page.frames = save_frames(tab)
        page.frames.cursor_can_move = vim.o.splitkeep ~= "cursor"
      end
    end
  end
  local function restore_foreground()
    if visit and in_call then
      if native then
        restore_command_height(entered, initial, pages, alternate)
      else
        reload_after_call(thread)
      end
    end
  end
  local function resize(width, rows)
    -- A native event between these assignments exposes a half-applied size.
    vim.cmd(("noautocmd keepjumps set columns=%d lines=%d"):format(width, rows))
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
        local page = pages[current]
        if page and not switch then
          page.written = true
          if page.temporary then
            local value = height(current)
            local old = tonumber(vim.v.option_old) or value
            observe_height_change(current, page.frames, page.temporary, old - value)
          end
        end
      end
    end,
  })
  local function restore(ok, ...)
    local removed, remove_err = pcall(api.nvim_del_autocmd, watcher)
    local restored, err = pcall(function()
      for tab, page in pairs(pages) do
        if page.temporary and api.nvim_tabpage_is_valid(tab) then
          keep_frame_changes(tab, page.frames, page.temporary)
        end
      end
      each_page(function(tab, page)
        local live = height(tab)
        if page.clamped and (page.written or live ~= page.clamped) then
          page.target = live
        else
          page.target = page.original
        end
      end)
      resize(orig_cols, orig_lines)
      local current = api.nvim_get_current_tabpage()
      each_page(function(tab, page)
        local function set_height(value)
          if height(tab) ~= value then
            if tab == api.nvim_get_current_tabpage() then
              vim.cmd("noautocmd set cmdheight=" .. value)
            else
              api.nvim_set_option_value("cmdheight", value, { tab = tab })
            end
          end
        end
        -- The global resize may leave a borrowed page at its temporary
        -- size or restore a foreground split with the wrong proportions.
        if page.frames and (page.reflow or tab ~= current) then
          set_height(page.original)
          restore_frames(tab, page.frames, page.target, page.reflow)
        end
        set_height(page.target)
      end, true)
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
    end, true)
    -- Restoring the alternate tab can still grow its selected split.
    for tab, page in pairs(pages) do
      if page.reflow then
        page.temporary = save_frames(tab)
      end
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
