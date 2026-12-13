local guard = require("devon.guard")
local style = require("devon.style")
local text = require("devon.text")
local theme = require("devon.theme")

local api = vim.api
local M = {}
local windows = {}
local buffer_watches = {}

---@class DevonChromeSlots
---@field left? DevonTitle
---@field center? DevonTitle
---@field right? DevonTitle
---@field counter? DevonFragment[]
---@field help_hint? DevonFragment[]

---@class DevonChromeFitOpts
---@field height? integer
---@field borderless_float? boolean
---@field compact_help? DevonFragment[]
---@field help_key? string | false
---@field icons? table<string, string>
---@field truncate? string
---@field gap? integer

---@class ChromeFitResult
---@field level 0 | 1 | 2 | 3 | 4 | 5
---@field left DevonFragment[]
---@field center DevonFragment[]
---@field right DevonFragment[]
---@field omit_winbar boolean

---@class DevonChromeWindow
---@field winid integer
---@field role? string
---@field style? DevonStyle
---@field inner_width? integer
---@field inner_height? integer
---@field border_title_width? integer
---@field title_pos? DevonPos
---@field footer_pos? DevonPos
---@field highlights? table<string, string>
---@field icons? DevonIconsSpec
---@field chrome_owner? any

---@class DevonChromeOpts: DevonChromeFitOpts
---@field highlights? table<string, string>
---@field border_title_width? integer
---@field title_pos? DevonPos
---@field footer_pos? DevonPos
---@field owner_token? any
---@field _right_only? { footer: table, winbar: string }

local function fragments(slot)
  return type(slot) == "string" and { slot } or slot or {}
end

local function fragment_text(fragment)
  return type(fragment) == "string" and fragment or fragment[1]
end

local function normalize(slot)
  local normalized = {}
  for _, fragment in ipairs(text.fit(fragments(slot), math.huge)) do
    if fragment_text(fragment) ~= "" then
      normalized[#normalized + 1] = fragment
    end
  end
  return normalized
end

local function display_width(region)
  local parts = {}
  for i, fragment in ipairs(region) do
    parts[i] = fragment_text(fragment)
  end
  return text.display_width(table.concat(parts))
end

local function join_regions(gap, ...)
  local joined = {}
  for _, region in ipairs({ ... }) do
    if #region > 0 then
      if #joined > 0 and gap ~= "" then
        joined[#joined + 1] = gap
      end
      vim.list_extend(joined, region)
    end
  end
  return joined
end

local function fit_result(level, left, center, right)
  return {
    level = level,
    left = left or {},
    center = center or {},
    right = right or {},
    omit_winbar = level == 5,
  }
end

---@param slots DevonChromeSlots
---@param width integer
---@param opts? DevonChromeFitOpts
---@return ChromeFitResult
function M.fit(slots, width, opts)
  opts = opts or {}
  if opts.borderless_float == true and (opts.height or 2) <= 1 then
    return fit_result(5)
  end

  local gap = string.rep(" ", math.max(0, opts.gap or 1))
  local left, center = normalize(slots.left), normalize(slots.center)
  local counter = normalize(slots.counter)
  local right = join_regions(gap, normalize(slots.right), counter)
  if display_width(join_regions(gap, left, center, right)) <= width then
    return fit_result(0, left, center, right)
  end
  if display_width(join_regions(gap, left, right)) <= width then
    return fit_result(1, left, nil, right)
  end

  local help = opts.compact_help or slots.help_hint
  if help == nil and opts.help_key ~= false then
    help = { { opts.help_key or "g?", "DevonKey" }, { " help", "DevonMuted" } }
  end
  local compact = join_regions(gap, normalize(help), counter)
  if display_width(join_regions(gap, left, compact)) <= width then
    return fit_result(2, left, nil, compact)
  end

  local available_left = width - display_width(counter) - (#left > 0 and #gap or 0)
  if #counter > 0 and available_left >= 1 then
    return fit_result(3, text.fit(left, available_left, opts), nil, counter)
  end
  return fit_result(4, text.fit(left, math.max(0, width), opts))
end

local function window_id(handle)
  local winid = handle.winid
  if type(winid) == "function" then
    winid = handle:winid()
  end
  if type(winid) == "number" and api.nvim_win_is_valid(winid) then
    return winid == 0 and api.nvim_get_current_win() or winid
  end
end

local function get_local(winid, option)
  return api.nvim_get_option_value(option, { win = winid, scope = "local" })
end

local writing_options = {}

local function set_local(winid, option, value)
  local previous = writing_options[winid]
  writing_options[winid] = option
  local ok, err = pcall(api.nvim_set_option_value, option, value, { win = winid, scope = "local" })
  writing_options[winid] = previous
  if not ok then
    error(err, 0)
  end
end

function M._writing_option(winid, name)
  return writing_options[winid] == name
end

local function write_option(state, name, value, live)
  live = live or get_local(state.winid, name)
  if live == value then
    return
  end
  local saved = state[name]
  local prior = saved and saved.written == live and saved.prior or live
  set_local(state.winid, name, value)
  state[name] = { prior = prior, written = value }
end

local function restore_option(state, name)
  local saved = state[name]
  state[name] = nil
  if
    saved
    and api.nvim_win_is_valid(state.winid)
    and get_local(state.winid, name) == saved.written
  then
    set_local(state.winid, name, saved.prior)
    return saved
  end
end

local function suspend_option(state, name, owner)
  local saved = state and state.owner == owner and restore_option(state, name)
  if saved then
    return function()
      if not state[name] and get_local(state.winid, name) == saved.prior then
        write_option(state, name, saved.written, saved.prior)
      end
    end
  end
end

-- Clear the outgoing buffer's local options while keeping its chrome watches and float surfaces.
function M._suspend_options(winid, owner)
  local window = windows[winid]
  if not window then
    return
  end
  local bar, focus = window.chrome, window.focus
  local resume_bar = suspend_option(bar, "winbar", owner)
  local resume_focus = suspend_option(focus, "winhighlight", owner)
  if resume_bar or resume_focus then
    return function()
      if resume_bar and window.chrome == bar then
        resume_bar()
      end
      if resume_focus and window.focus == focus then
        resume_focus()
      end
    end
  end
end

local function watch_cursor(state, enabled)
  if enabled and state.bufnr then
    if not state.cursor_autocmd then
      state.cursor_autocmd = api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
        group = state.augroup,
        buffer = state.bufnr,
        callback = state.coalescer.trigger,
      })
    end
  elseif state.cursor_autocmd then
    pcall(api.nvim_del_autocmd, state.cursor_autocmd)
    state.cursor_autocmd = nil
  end
end

local function stop_content_watch(state)
  local bufnr = state.bufnr
  if not bufnr then
    return
  end
  buffer_watches[bufnr][state.winid] = nil
  theme._watch_widths(state, nil)
  state.coalescer.cancel()
  watch_cursor(state, false)
  state.bufnr, state.coalescer, state.refresh = nil, nil, nil
end

local function footer_surface(config)
  return { chunks = config.footer, pos = config.footer_pos }
end

local function restore_footer(state)
  local saved = state.right_footer
  state.right_footer = nil
  if saved and api.nvim_win_is_valid(state.winid) then
    local live = footer_surface(api.nvim_win_get_config(state.winid))
    if vim.deep_equal(saved.written, live) then
      api.nvim_win_set_config(state.winid, {
        footer = saved.prior.chunks or "",
        footer_pos = saved.prior.pos,
      })
    end
  end
end

local function release_chrome(window)
  local state = window.chrome
  window.chrome = nil
  theme._set_active_icons(state, nil)
  stop_content_watch(state)
  -- Neovim remembers local window options when a buffer is displayed again.
  if
    not state.raw_bufnr
    or (api.nvim_win_is_valid(state.winid) and api.nvim_win_get_buf(state.winid) == state.raw_bufnr)
  then
    restore_option(state, "winbar")
  end
  restore_footer(state)
  -- A repurposed modal float survives its old buffer. Only remove surfaces
  -- whose content and position still match the last Devon write.
  local modal = state.modal
  if
    modal
    and api.nvim_win_is_valid(state.winid)
    and api.nvim_win_get_buf(state.winid) ~= modal.bufnr
  then
    local live, clear = api.nvim_win_get_config(state.winid), {}
    for _, field in ipairs({ "title", "footer" }) do
      local pos = field .. "_pos"
      if modal[field] and live[pos] == modal[pos] and vim.deep_equal(live[field], modal[field]) then
        clear[field] = ""
      end
    end
    if next(clear) then
      api.nvim_win_set_config(state.winid, clear)
    end
  end
end

local function release_focus(window)
  local focus = window.focus
  window.focus = nil
  restore_option(focus, "winhighlight")
end

local function release(window, owner_token, closing)
  if window.chrome and (closing or window.chrome.owner == owner_token) then
    release_chrome(window)
  end
  if window.focus and (closing or window.focus.owner == owner_token) then
    release_focus(window)
  end
  if not window.chrome and not window.focus then
    windows[window.winid] = nil
    pcall(api.nvim_del_augroup_by_id, window.augroup)
  end
end

---@param winid integer
---@param owner_token? any
function M.restore(winid, owner_token)
  if winid == 0 then
    winid = api.nvim_get_current_win()
  end
  local window = windows[winid]
  if window then
    release(window, owner_token)
  end
end

local function track_window(winid)
  local window = windows[winid]
  if window then
    return window
  end

  window = {
    winid = winid,
    augroup = api.nvim_create_augroup("DevonChrome" .. winid, { clear = false }),
  }
  api.nvim_create_autocmd("WinClosed", {
    group = window.augroup,
    pattern = tostring(winid),
    callback = function()
      release(window, nil, true)
    end,
  })
  -- A non-nested host callback can close the window without WinClosed.
  api.nvim_create_autocmd("SafeState", {
    group = window.augroup,
    callback = function()
      if not api.nvim_win_is_valid(winid) then
        release(window, nil, true)
      end
    end,
  })
  windows[winid] = window
  return window
end

local function displays_buffer(state)
  local winid = state.winid
  local window = windows[winid]
  return window
    and window.chrome == state
    and api.nvim_win_is_valid(winid)
    and api.nvim_win_get_buf(winid) == state.bufnr
end

local function visible_chrome(state)
  if not displays_buffer(state) then
    return false
  end
  local config = api.nvim_win_get_config(state.winid)
  local bar = state.winbar
  return not config.hide
    and (
      (config.title and #config.title > 0)
      or (config.footer and #config.footer > 0)
      or (bar ~= nil and bar.written ~= "" and get_local(state.winid, "winbar") == bar.written)
    )
end

local function attach_buffer(bufnr)
  local watches = buffer_watches[bufnr]
  if watches then
    return watches
  end

  -- Lua buffer attachments detach on callback return or buffer unload. Reuse
  -- one attachment per buffer and unlink released windows immediately.
  watches = {}
  local function on_lines()
    local total = api.nvim_buf_line_count(bufnr)
    for _, state in pairs(watches) do
      if not displays_buffer(state) then
        stop_content_watch(state)
      elseif total ~= state.line_count then
        local overflowing = total > state.height
        if
          overflowing ~= (state.line_count > state.height)
          or (overflowing and (state.has_footer or #tostring(total) ~= #tostring(state.line_count)))
        then
          state.coalescer.trigger()
        end
      end
    end
    if next(watches) == nil then
      buffer_watches[bufnr] = nil
      return true
    end
  end
  local function on_detach()
    for _, state in pairs(watches) do
      stop_content_watch(state)
    end
    if buffer_watches[bufnr] == watches then
      buffer_watches[bufnr] = nil
    end
  end
  if
    api.nvim_buf_attach(
      bufnr,
      false,
      { on_lines = on_lines, on_reload = on_lines, on_detach = on_detach }
    )
  then
    buffer_watches[bufnr] = watches
    return watches
  end
end

local function reflow(state)
  state.reflow = true
  state.coalescer.trigger()
end

-- Standalone splits follow the user's divider, without moving it back.
function M._resize_split(handle, winid)
  local state = windows[winid] and windows[winid].chrome
  if state and state.owner == handle.chrome_owner and displays_buffer(state) then
    if
      api.nvim_win_get_width(winid) ~= state.width
      or api.nvim_win_get_height(winid) ~= state.height
    then
      reflow(state)
    end
  end
end

local function watch_content(state, bufnr, refresh)
  if state.bufnr == bufnr then
    -- The explicit apply renders immediately and supersedes queued updates.
    state.coalescer.cancel()
  else
    stop_content_watch(state)
    local watches = attach_buffer(bufnr)
    if not watches then
      return
    end
    state.bufnr = bufnr
    state.coalescer = guard.coalesce(function()
      if displays_buffer(state) then
        local full = state.reflow
        state.reflow = false
        state.refresh(full)
      else
        stop_content_watch(state)
      end
    end)
    watches[state.winid] = state
    theme._watch_widths(state, reflow)
  end
  state.reflow = false
  state.refresh = refresh
end

local function native_chunks(region, highlights)
  local chunks = {}
  for _, fragment in ipairs(region) do
    local str = fragment_text(fragment)
    if str ~= "" then
      local hl = type(fragment) == "table" and fragment[2]
      chunks[#chunks + 1] = { str, hl and theme.resolve_hl(hl, highlights) or nil }
    end
  end
  return chunks
end

local function set_surface(update, cfg, name, chunks, pos)
  local pos_key = name .. "_pos"
  if #chunks == 0 then
    if cfg[name] ~= nil then
      update[name] = ""
    end
  elseif cfg[pos_key] ~= pos or not vim.deep_equal(cfg[name], chunks) then
    update[name] = chunks
    update[pos_key] = pos
  end
end

local function configure(winid, update)
  if next(update) ~= nil then
    api.nvim_win_set_config(winid, update)
  end
end

local function footer_chunks(winid, total, slots, opts, width)
  local counter
  if total > opts.height then
    local position = api.nvim_win_get_cursor(winid)[1] .. "/" .. total
    if text.display_width(position) <= width then
      counter = { { position, "DevonMuted" } }
    end
  end

  local fit =
    M.fit({ right = slots.right, help_hint = slots.help_hint, counter = counter }, width, opts)
  local right = fit.right
  if fit.level == 4 then
    right = counter or text.fit(fragments(slots.right), width, opts)
  end
  return native_chunks(right, opts.highlights)
end

local function apply_right_footer(state, cfg, slots, opts, width)
  local live = footer_surface(cfg)
  local saved = state.right_footer
  local prior = opts._right_only.footer
  if not vim.deep_equal(saved and saved.written or prior, live) then
    return
  end
  local right = join_regions(opts.icons.hint_sep, fragments(prior.chunks), fragments(slots.right))
  local chunks = footer_chunks(state.winid, state.line_count, { right = right }, opts, width)
  local update = {}
  set_surface(update, cfg, "footer", chunks, prior.pos or opts.footer_pos)
  if next(update) then
    configure(state.winid, update)
    state.right_footer = {
      prior = prior,
      written = footer_surface(api.nvim_win_get_config(state.winid)),
    }
  end
end

local modal_roles = {
  modal = true,
  prompt = true,
  confirm = true,
  select = true,
  help = true,
  composer = true,
}

local function owns_surface(state, cfg, name)
  local pos = name .. "_pos"
  return cfg[pos] == state[pos] and vim.deep_equal(cfg[name], state[name])
end

-- Neovim drops both native surfaces when removing a border. Retain only
-- host overrides across fit rescue. A cleared surface stays distinct from
-- the last Devon write, so later reflows continue to respect that choice.
function M._prepare_resize(handle, live, desired)
  if (live.border == "none") == (desired.border == "none") then
    return
  end
  local window = windows[window_id(handle)]
  local state = window and window.chrome
  if not state or state.owner ~= handle.chrome_owner or not displays_buffer(state) then
    return
  end
  if desired.border == "none" then
    state.parked = {}
    for _, name in ipairs({ "title", "footer" }) do
      local pos = name .. "_pos"
      if owns_surface(state, live, name) then
        state[name], state[pos] = nil, nil
      else
        state.parked[name], state.parked[pos] = live[name], live[pos]
      end
    end
  elseif state.parked then
    for _, name in ipairs({ "title", "footer" }) do
      if not live[name] and state.parked[name] then
        local pos = name .. "_pos"
        desired[name], desired[pos] = state.parked[name], state.parked[pos]
      end
    end
    state.parked = nil
  end
end

local function apply_bordered(state, cfg, edges, slots, opts, width, title_width, refresh)
  local update = {}
  -- A host can replace one surface while the others still belong to Devon.
  local function write(name, chunks, pos)
    local key = name .. "_pos"
    if refresh and not owns_surface(state, cfg, name) then
      return
    end
    set_surface(update, cfg, name, chunks, pos)
    state[name] = #chunks > 0 and chunks or nil
    state[key] = #chunks > 0 and pos or nil
  end
  if title_width then
    local title = {}
    if edges.top > 0 then
      local slot = opts.title_pos == "center" and slots.center or slots.left
      local fitted = text.fit(fragments(slot or slots.center), title_width, opts)
      title = native_chunks(fitted, opts.highlights)
    end
    write("title", title, opts.title_pos)
  end
  local footer = state.has_footer
      and footer_chunks(state.winid, state.line_count, slots, opts, width)
    or {}
  write("footer", footer, opts.footer_pos)
  configure(state.winid, update)
  if state.modal then
    for key, value in pairs(update) do
      state.modal[key] = value
    end
  end
  local restored = restore_option(state, "winbar")
  if not refresh or restored then
    state.last_bar = get_local(state.winid, "winbar")
  end
end

local function winbar_part(region, highlights, counter_format)
  local parts = {}
  for i, fragment in ipairs(region) do
    local str = fragment_text(fragment):gsub("%%", "%%%%")
    if counter_format and i == #region then
      str = counter_format
    end
    local hl = type(fragment) == "table" and fragment[2]
    if hl then
      hl = theme.resolve_hl(hl, highlights)
      if type(hl) == "table" then
        hl = hl[#hl]
      end
      -- Highlight names occupy statusline syntax, while fragment text is literal.
      if hl and hl:match("^[a-zA-Z0-9_.@%-]+$") then
        str = "%#" .. hl .. "#" .. str .. "%*"
      end
    end
    parts[#parts + 1] = str
  end
  return table.concat(parts)
end

local function render_winbar(slots, total, width, opts)
  local fit_slots = vim.tbl_extend("force", {}, slots)
  fit_slots.counter = nil
  local counter_format
  if total > opts.height then
    -- Reserve enough cells for the counter even when the cursor reaches the last line.
    fit_slots.counter = { { total .. "/" .. total, "DevonMuted" } }
    counter_format = "%l/%L"
  end
  local fit = M.fit(fit_slots, width, opts)
  if fit.omit_winbar then
    return ""
  end
  if counter_format and fit.level == 4 then
    fit_slots.counter = { { "100", "DevonMuted" } }
    fit = M.fit(fit_slots, width, opts)
    counter_format = "%P"
  end
  local left = winbar_part(fit.left, opts.highlights)
  local center = winbar_part(fit.center, opts.highlights)
  local right = winbar_part(fit.right, opts.highlights, fit.level <= 3 and counter_format or nil)
  if center ~= "" then
    return left .. "%=" .. center .. "%=" .. right
  end
  return right ~= "" and left .. "%=" .. right or left
end

local function paint(state, handle, bufnr, slots, opts, refresh)
  local winid = state.winid
  local cfg = api.nvim_win_get_config(winid)
  local live_width, live_height = api.nvim_win_get_width(winid), api.nvim_win_get_height(winid)
  local width = math.min(handle.inner_width or live_width, live_width)
  local height = math.min(handle.inner_height or live_height, live_height)
  local total = api.nvim_buf_line_count(bufnr)
  local is_float = cfg.relative ~= ""
  local edges = style.border_edges(cfg.border)
  local bordered = is_float and (edges.top > 0 or edges.bottom > 0)

  state.line_count, state.width, state.height = total, width, height
  state.has_footer = bordered and edges.bottom > 0
  watch_cursor(state, state.has_footer and total > height)
  opts.height = height
  opts.borderless_float = is_float and not bordered

  if bordered then
    if opts._right_only then
      if state.has_footer then
        apply_right_footer(state, cfg, slots, opts, width)
      end
      restore_option(state, "winbar")
      state.last_bar = nil
    else
      local title_width = refresh ~= "content"
        and math.min(opts.border_title_width or handle.border_title_width or width, live_width)
      apply_bordered(state, cfg, edges, slots, opts, width, title_width, refresh)
    end
  else
    if opts._right_only then
      restore_footer(state)
    elseif not refresh and is_float then
      local update = {}
      for _, name in ipairs({ "title", "footer" }) do
        local pos = name .. "_pos"
        set_surface(update, cfg, name, {}, opts[pos])
        state[name], state[pos] = nil, nil
      end
      configure(winid, update)
    end
    local live = get_local(winid, "winbar")
    local expected = state.last_bar or (opts._right_only and opts._right_only.winbar)
    if not refresh or live == expected then
      state.last_bar = render_winbar(slots, total, width, opts)
      write_option(state, "winbar", state.last_bar, live)
    end
  end
end

---@param handle DevonWin | DevonChromeWindow
---@param slots DevonChromeSlots
---@param opts? DevonChromeOpts
function M.apply(handle, slots, opts)
  local winid = window_id(handle)
  if not winid then
    return
  end

  theme.ensure_highlights()
  local bufnr = api.nvim_win_get_buf(winid)
  local win_style = handle.style or {}
  local role = handle.role or win_style.role
  local overrides = opts or {}
  local icon_spec = overrides.icons or handle.icons or win_style.icons
  local icons = overrides._right_only and theme._measure_icons(icon_spec)
    or theme.resolve_icons(icon_spec)
  opts = vim.tbl_extend("force", {
    highlights = handle.highlights or win_style.highlights,
    help_key = role ~= "code" and "g?",
    title_pos = handle.title_pos
      or win_style.title_pos
      or (modal_roles[role] and "center" or "left"),
    footer_pos = handle.footer_pos or "right",
  }, overrides, { icons = icons })

  local window = track_window(winid)
  local owner = opts.owner_token or handle.chrome_owner
  if window.chrome and owner ~= nil and window.chrome.owner ~= owner then
    release_chrome(window)
  end
  local state = window.chrome or { winid = winid, augroup = window.augroup, owner = owner }
  window.chrome = state
  if not opts._preserve then
    state.parked = nil
  end
  state.highlight_override = overrides.highlights
  if role == "prompt" or role == "confirm" then
    state.modal = state.modal or { bufnr = bufnr }
  end
  state.raw_bufnr = opts._right_only and bufnr or nil
  theme._set_active_icons(state, icon_spec, visible_chrome)
  theme._widths(state)
  watch_content(state, bufnr, function(full)
    if full then
      opts.icons = theme._measure_icons(icon_spec)
    end
    paint(state, handle, bufnr, slots, opts, full and "width" or "content")
  end)
  paint(state, handle, bufnr, slots, opts, (opts._right_only or opts._preserve) and "width" or nil)
end

-- Geometry changes must not reclaim surfaces that a host has replaced.
function M._refresh(handle)
  local window = windows[window_id(handle)]
  local state = window and window.chrome
  if state and state.owner == handle.chrome_owner and displays_buffer(state) then
    state.coalescer.cancel()
    state.reflow = false
    state.refresh(true)
  end
end

function M._update_slot(handle, slot, value)
  if vim.deep_equal(handle.chrome_slots[slot], value) then
    return
  end
  local window = windows[window_id(handle)]
  local state = window and window.chrome
  if not state or not state.refresh or handle.role == "code" then
    handle:set_chrome(slot, value)
    return
  end
  handle.chrome_slots[slot] = value
  M._refresh(handle)
end

-- Bind right chrome on a raw window without replacing managed window chrome.
function M._bind_right(winid, bufnr, owner, opts)
  local prior = {
    footer = footer_surface(api.nvim_win_get_config(winid)),
    winbar = get_local(winid, "winbar"),
  }
  local last_right, last_width, last_height
  return function(right)
    if not right then
      last_right = nil
      M.restore(winid, owner)
      return
    end
    if not api.nvim_win_is_valid(winid) or api.nvim_win_get_buf(winid) ~= bufnr then
      return
    end
    local window = windows[winid]
    if window and window.chrome and window.chrome.owner ~= owner then
      return
    end
    local width, height = api.nvim_win_get_width(winid), api.nvim_win_get_height(winid)
    if
      window
      and window.chrome
      and last_width == width
      and last_height == height
      and vim.deep_equal(last_right, right)
    then
      return
    end
    local setup = opts.setup_opts or {}
    M.apply({ winid = winid, chrome_owner = owner }, { right = right }, {
      _right_only = prior,
      help_key = setup.help_key,
      icons = opts.icons,
      highlights = opts.highlights,
    })
    last_right, last_width, last_height = right, width, height
  end
end

---@param handle DevonWin | DevonChromeWindow
---@param active boolean
function M.set_focus(handle, active)
  local win_style = handle.style or {}
  if (handle.role or win_style.role) == "code" then
    return
  end
  local winid = window_id(handle)
  if not winid then
    return
  end

  theme.ensure_highlights()
  local window = track_window(winid)
  local owner = handle.chrome_owner
  if window.focus and owner ~= nil and window.focus.owner ~= owner then
    release_focus(window)
  end
  local focus = window.focus or { winid = winid, owner = owner }
  window.focus = focus

  local cfg = api.nvim_win_get_config(winid)
  local title = active and "DevonTitleActive" or "DevonTitle"
  local chrome = window.chrome
  local highlights = (chrome and chrome.highlight_override)
    or handle.highlights
    or win_style.highlights
  local entries
  if cfg.relative ~= "" then
    entries = {
      { "Normal", "DevonNormal" },
      { "FloatBorder", active and "DevonBorderActive" or "DevonBorder" },
      { "FloatTitle", title },
      { "FloatFooter", "DevonFooter" },
    }
  else
    entries = { { "WinBar", title }, { "WinBarNC", "DevonTitle" } }
  end

  local replaced, parts = {}, {}
  for _, entry in ipairs(entries) do
    replaced[entry[1]:lower()] = true
  end
  local live = get_local(winid, "winhighlight")
  local saved = focus.winhighlight
  local base = saved and live == saved.written and saved.prior or live
  for entry in base:gmatch("[^,]+") do
    local name = entry:match("^[^:]+")
    if name and not replaced[name:lower()] then
      parts[#parts + 1] = entry
    end
  end
  for _, entry in ipairs(entries) do
    parts[#parts + 1] = entry[1] .. ":" .. theme.resolve_hl(entry[2], highlights)
  end
  write_option(focus, "winhighlight", table.concat(parts, ","), live)
end

return M
