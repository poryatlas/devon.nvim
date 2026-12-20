local buf = require("devon.buf")
local chrome = require("devon.chrome")
local guard = require("devon.guard")
local style = require("devon.style")
local theme = require("devon.theme")

local api = vim.api
local M = {}

---@class DevonWindowOpts: DevonWinOpts
---@field setup_opts? table
---@field tabpage? integer -- Target tabpage for a float.
---@field on_buf_change? fun(handle: DevonWindowHandle) -- Internal callback for native switches.

---@class DevonWindowHandle: DevonWin
---@field mode "float" | "split"
---@field state "closed" | "open" | "hidden" | "destroyed"
---@field _winid? integer
---@field _bufnr integer
---@field _binding? table
---@field _borrowed_bufnr? integer
---@field _borrow_token? table
---@field _editable_bufnr? integer
---@field _prompt_reservation? table
---@field parked_split? { anchor_win: integer, direction: string, size: integer, tabpage: integer, size_override?: DevonSize }
---@field role string
---@field client? string
---@field attachment DevonAttachmentMode
---@field style DevonWindowOpts
---@field origin? { tabpage: integer, winid: integer, zindex?: integer, anchor_win?: integer }
---@field chrome_owner table
---@field registry_id? integer
---@field retiring? boolean
local Win = {}
Win.__index = Win

---@type table<integer, table<DevonWindowHandle, boolean>>
local active_editable_wins = {}
local finish_external_close

local function valid_win(winid)
  return type(winid) == "number" and winid > 0 and api.nvim_win_is_valid(winid)
end

local function buffer_number(bufnr)
  if bufnr == 0 then
    return api.nvim_get_current_buf()
  end
  if type(bufnr) == "number" and bufnr > 0 and bufnr % 1 == 0 and api.nvim_buf_is_valid(bufnr) then
    return bufnr
  end
end

local function is_ordinary(winid)
  if not valid_win(winid) then
    return false
  end
  local cfg = api.nvim_win_get_config(winid)
  return cfg.relative == "" and not cfg.external
end

local function ordinary_windows(tabpage)
  return vim.tbl_filter(is_ordinary, api.nvim_tabpage_list_wins(tabpage))
end

local function ordinary_window(tabpage, excluded)
  local current = api.nvim_get_current_win()
  local first
  for _, winid in ipairs(ordinary_windows(tabpage)) do
    if winid ~= excluded then
      if winid == current then
        return winid
      end
      first = first or winid
    end
  end
  return first
end

local function split_axis(direction)
  return (direction == "left" or direction == "right") and "width" or "height"
end

local function edge_window(node, trailing)
  while node[1] ~= "leaf" do
    local children = node[2]
    node = children[trailing and #children or 1]
  end
  return node[2]
end

local function split_parent(node, winid)
  local kind, children = node[1], node[2]
  if kind == "leaf" then
    return
  end
  for index, child in ipairs(children) do
    if child[1] == "leaf" and child[2] == winid then
      return kind, children, index
    end
    local parent, siblings, child_index = split_parent(child, winid)
    if parent then
      return parent, siblings, child_index
    end
  end
end

local function contains_window(frame, id)
  return frame and id and ((frame[1] == "leaf" and frame[2] == id) or split_parent(frame, id))
end

local function split_neighbor(winid, tabpage, preferred, host)
  local kind, siblings, index =
    split_parent(vim.fn.winlayout(api.nvim_tabpage_get_number(tabpage)), winid)
  if not kind then
    return
  end
  local before = kind == "row" and "left" or "above"
  local after = kind == "row" and "right" or "below"
  local previous, following = siblings[index - 1], siblings[index + 1]
  -- A moved split can still share a boundary with the same host, now on
  -- the opposite side. Prefer that boundary over the constructor's hint.
  if contains_window(following, host) then
    preferred = before
  elseif contains_window(previous, host) then
    preferred = after
  end
  if following and (preferred == before or not previous) then
    return edge_window(following, false), before, following
  end
  if previous then
    return edge_window(previous, true), after, previous
  end
end

local function anchor_window(opts)
  local anchor = opts.win or opts.owner_win or opts.anchor or opts.owner
  if type(anchor) == "table" then
    return anchor.layout:winid(anchor.pane)
  end
  return anchor
end

local function popup_anchor(opts, origin)
  local anchor = anchor_window(opts)
  if not anchor or anchor == 0 then
    return origin.anchor_win or origin.winid
  end
  return anchor
end

local function validate_tabpage(tabpage, winid)
  if tabpage == nil then
    return
  end
  assert(
    type(tabpage) == "number"
      and tabpage > 0
      and tabpage % 1 == 0
      and api.nvim_tabpage_is_valid(tabpage),
    "invalid float tabpage"
  )
  assert(not winid or api.nvim_win_get_tabpage(winid) == tabpage, "cannot retarget a live float")
end

local function popup_geometry(self, opts, origin, observed_tab)
  local tabpage = self._winid and api.nvim_win_get_tabpage(self._winid)
    or opts.tabpage
    or origin.tabpage
  local anchor = popup_anchor(opts, origin)
  if observed_tab and observed_tab ~= tabpage then
    return { fits = false }, anchor
  end
  if opts.relative == "win" or opts.relative == "cursor" then
    if not valid_win(anchor) then
      return { fits = false }, anchor
    end
    if api.nvim_win_get_tabpage(anchor) ~= tabpage then
      -- Automatic resize can race a host moving the anchor to another tab.
      assert(observed_tab, "float anchor is outside its tabpage")
      return { fits = false }, anchor
    end
  end
  local owner_zindex
  if valid_win(anchor) then
    owner_zindex = api.nvim_win_get_config(anchor).zindex
  elseif anchor == origin.winid then
    owner_zindex = origin.zindex
  end
  local geo_opts = vim.tbl_extend("force", opts, {
    role = self.role,
    win = anchor,
    owner_win = anchor,
    owner_zindex = opts.owner_zindex or owner_zindex,
  })
  if not self.layout_managed then
    local rect = style._editor_rect(tabpage, self.editor_rect, self.resize_update)
    self.editor_rect = rect
    if opts.relative ~= "win" then
      geo_opts.avail_height = opts.avail_height or rect.height or 0
      geo_opts.avail_row = opts.avail_row or (opts.relative ~= "cursor" and rect.row or nil)
    end
  end
  local geo = style.popup_opts(geo_opts, self.setup_opts)
  geo.config.border = geo.border
  -- Native minimal style changes options implicitly. Devon tracks its own local writes.
  geo.config.style = nil
  return geo, anchor
end

local function split_geometry(self, opts, target)
  return style.split_opts(
    vim.tbl_extend("force", opts, { role = self.role, win = target }),
    self.setup_opts
  )
end

local function configure_float(winid, cfg, anchor)
  cfg.noautocmd = nil
  if cfg.relative == "cursor" and anchor ~= api.nvim_get_current_win() then
    api.nvim_win_call(anchor, function()
      api.nvim_win_set_config(winid, cfg)
    end)
  else
    api.nvim_win_set_config(winid, cfg)
  end
end

local function restore_focus(origin, excluded)
  if
    origin
    and origin.winid ~= excluded
    and api.nvim_tabpage_is_valid(origin.tabpage)
    and valid_win(origin.winid)
    and api.nvim_win_get_tabpage(origin.winid) == origin.tabpage
    and not api.nvim_win_get_config(origin.winid).hide
  then
    return pcall(api.nvim_set_current_win, origin.winid)
  end
  return false
end

M._restore_focus = restore_focus

local function local_option(winid, name)
  return api.nvim_get_option_value(name, { win = winid, scope = "local" })
end

local function set_local_option(self, winid, name, value)
  local writing = self.writing_option
  self.writing_option = name
  local ok, err = pcall(api.nvim_set_option_value, name, value, { win = winid, scope = "local" })
  self.writing_option = writing
  if not ok then
    error(err, 0)
  end
end

local function canonical_win_opts(win_opts)
  if win_opts == nil or win_opts == "inherit" then
    return win_opts
  end
  assert(type(win_opts) == "table", "win_opts must be a table or 'inherit'")
  local canonical = {}
  for key, value in pairs(win_opts) do
    assert(type(key) == "string", "win_opts keys must be option names")
    local info = api.nvim_get_option_info2(key, {})
    local name = info.name
    assert(info.scope == "win", "win_opts requires a window option: " .. name)
    assert(name ~= "winblend", "win_opts cannot set winblend")
    assert(
      (name ~= "statuscolumn" and name ~= "winbar")
        or type(value) ~= "string"
        or (
          not value:find("v:lua", 1, true)
          and not value:lower():find("luaeval", 1, true)
          and not value:find("%!", 1, true)
        ),
      "win_opts cannot set Lua callbacks in " .. name
    )
    if key == name or canonical[name] == nil then
      canonical[name] = value
    end
  end
  return canonical
end

local function resolve_options(self)
  local resolve = self.mode == "float" and style.popup_opts or style.split_opts
  return resolve({ role = self.role, win_opts = self.style.win_opts }, self.setup_opts).win_opts
end

local function apply_options(self, win_opts)
  if self.role == "code" or win_opts == "inherit" then
    return
  end
  local winid = self._winid
  for name, value in pairs(win_opts) do
    local live = local_option(winid, name)
    if live ~= value then
      self.applied_options[name] = { prior = live, written = value }
      set_local_option(self, winid, name, value)
    end
  end
end

local function release_options(self, winid, skip_pin)
  local saved = self.applied_options
  self.applied_options = {}
  for name, option in pairs(saved) do
    if
      (not skip_pin or name ~= "winfixbuf")
      and valid_win(winid)
      and local_option(winid, name) == option.written
    then
      set_local_option(self, winid, name, option.prior)
    else
      saved[name] = nil
    end
  end
  return saved
end

local function attachment_mode(bufnr, attachment, role, fallback)
  local record = buf.record(bufnr)
  return (record and record.mode == "borrowed_readonly" and record.mode)
    or attachment
    or (role == "code" and "borrowed_readonly")
    or (record and record.mode)
    or fallback
    or "lent_display"
end

local function requested_binding(self, bufnr, opts)
  local reservation = opts._prompt_reservation
  if not reservation and bufnr == self._bufnr then
    reservation = self._prompt_reservation
  end
  buf._check_binding(bufnr, reservation)
  local role = opts.role or self.base_role
  local mode =
    attachment_mode(bufnr, opts.attachment, role, bufnr == self._bufnr and self.attachment)
  return {
    bufnr = bufnr,
    attachment = mode,
    role = mode == "borrowed_readonly" and "code" or role,
    reservation = reservation,
  }
end

local function claim_borrow(self, binding)
  if binding.attachment == "borrowed_readonly" and self._borrowed_bufnr ~= binding.bufnr then
    binding.token = buf._attach_borrow(binding.bufnr, { role = binding.role, client = self.client })
  end
end

local function discard_borrow(binding)
  if binding.token then
    buf.detach(binding.bufnr, binding.token)
  end
end

local function set_borrow(self, bufnr, token)
  if token ~= self._borrow_token then
    local previous, grant = self._borrowed_bufnr, self._borrow_token
    self._borrowed_bufnr, self._borrow_token = bufnr, token
    if grant then
      buf.detach(previous, grant)
    end
  end
end

local function set_editable_binding(self, bufnr)
  local previous = self._editable_bufnr
  if previous == bufnr then
    return
  end
  self._editable_bufnr = nil
  if previous then
    local active = active_editable_wins[previous]
    active[self] = nil
    if next(active) == nil then
      active_editable_wins[previous] = nil
      buf.set_editable_locked(previous, true)
    end
  end
  if bufnr then
    local active = active_editable_wins[bufnr] or {}
    active[self] = true
    active_editable_wins[bufnr] = active
    self._editable_bufnr = bufnr
    buf.set_editable_locked(bufnr, false)
  end
end

local function publish_binding(self, binding)
  self._binding = binding
  self._prompt_reservation = binding.reservation
  self._bufnr, self.attachment, self.role = binding.bufnr, binding.attachment, binding.role
  if not self.layout_managed then
    buf._sync_displays(self, binding.bufnr)
    self.owned_scratch = self.owned_bufnr ~= nil or self.display_holds ~= nil
    guard._set_owned_scratch(self.registry_id, self.owned_scratch)
  end
end

local function activate_binding(self, binding)
  local token = binding.token
  if binding.attachment == "borrowed_readonly" and self._borrowed_bufnr == binding.bufnr then
    token = self._borrow_token
  end
  binding.token = nil
  publish_binding(self, binding)
  set_borrow(self, token and binding.bufnr, token)
  set_editable_binding(self, binding.attachment == "owned_editable" and binding.bufnr or nil)
end

local function adopt_redirect(self, bufnr)
  local binding = { bufnr = bufnr, attachment = "borrowed_readonly", role = "code" }
  claim_borrow(self, binding)
  activate_binding(self, binding)
end

local function apply_chrome(self, preserve)
  if self.role ~= "code" or next(self.chrome_slots) ~= nil then
    local help_key = self.style.help_key
    if help_key == nil and self.setup_opts then
      help_key = self.setup_opts.help_key
    end
    if self.role == "code" then
      help_key = false
    end
    chrome.apply(
      self,
      self.chrome_slots,
      { help_key = help_key, footer_pos = self.style.footer_pos, _preserve = preserve }
    )
  end
  chrome.set_focus(self, api.nvim_get_current_win() == self._winid)
end

local function clear_surfaces(winid)
  local cfg = api.nvim_win_get_config(winid)
  if cfg.title or cfg.footer then
    api.nvim_win_set_config(winid, { title = "", footer = "" })
  end
end

local function resume_options(self, winid)
  local leaving = self.leaving_options
  self.leaving_options = nil
  if not leaving or self.retiring or api.nvim_win_get_buf(winid) ~= self._bufnr then
    return
  end
  for name, option in pairs(leaving.options) do
    if local_option(winid, name) == option.prior then
      self.applied_options[name] = option
      set_local_option(self, winid, name, option.written)
    end
  end
  if leaving.resume_chrome then
    leaving.resume_chrome()
  end
end

-- Refit inline content on either a window resize or a change to cell widths.
-- The owner disposes the event group and cancels queued work on close.
function M._watch_width(group, winid, refresh)
  local width = buf._text_width(winid)
  local pending = guard.coalesce(function()
    if valid_win(winid) then
      width = buf._text_width(winid)
      refresh(width)
    end
  end)
  api.nvim_create_autocmd({ "VimResized", "WinResized", "SafeState" }, {
    group = group,
    callback = function()
      if valid_win(winid) and buf._text_width(winid) ~= width then
        pending.trigger()
      end
    end,
  })
  theme._watch_widths(pending, pending.trigger)
  return function()
    theme._watch_widths(pending, nil)
    pending.cancel()
  end
end

local function stop_watching(self)
  if self.stop_reflow then
    self.stop_reflow()
    self.stop_reflow = nil
  end
  if self.resize_update then
    self.resize_update.cancel()
    self.resize_update = nil
  end
  self.editor_rect = nil
  if self.focus_update then
    self.focus_update.cancel()
    self.focus_update = nil
  end
  if self.augroup then
    pcall(api.nvim_del_augroup_by_id, self.augroup)
    self.augroup = nil
  end
end

local function finish_close(self)
  if self._winid then
    buf._track_window(self._winid, nil)
  end
  if self.modal_close then
    self.modal_close.window = nil
    self.modal_close.on_lost = nil
    self.modal_close = nil
  end
  self._winid, self.parked_split, self.origin = nil, nil, nil
  self.state = "closed"
  set_borrow(self)
  set_editable_binding(self)
end

local function release_window(self, winid)
  self.leaving_options = nil
  local ok, err = pcall(function()
    chrome.restore(winid, self.chrome_owner)
    release_options(self, winid)
  end)
  stop_watching(self)
  return ok, err
end

-- Release a window that the editor will keep after the handle closes.
function Win:_release_window()
  local ok, err = release_window(self, self._winid)
  finish_close(self)
  if not ok then
    error(err, 0)
  end
end

function Win:_sync_buffer(check_attachment)
  local winid = self:winid()
  if not winid or self.swapping or self.opening or self.closing or self.retiring then
    return false
  end
  local actual = api.nvim_win_get_buf(winid)
  if actual == self._bufnr then
    local record = check_attachment
      and self.attachment ~= "borrowed_readonly"
      and buf.record(actual)
    if not record or record.mode ~= "borrowed_readonly" then
      return false
    end
  elseif not buf._can_bind(actual) then
    -- The editor already performed this switch before BufEnter. Declining
    -- a private draft here must not throw from a native event or adopt it.
    local prior = self._bufnr
    if api.nvim_buf_is_valid(prior) and buf._can_bind(prior, self._prompt_reservation) then
      local leaving = self.leaving_options
      self.swapping = prior
      local ok, err = pcall(buf._swap_display_buffer, winid, actual, prior)
      self.swapping = nil
      if not ok then
        error(err, 0)
      end
      if self:winid() == winid and api.nvim_win_get_buf(winid) == prior then
        resume_options(self, winid)
        if leaving and leaving.tick == api.nvim_buf_get_changedtick(prior) then
          api.nvim_win_call(winid, function()
            if api.nvim_get_current_buf() == prior then
              vim.fn.winrestview(leaving.view)
            end
          end)
        end
      end
    end
    return false
  end
  self.leaving_options = nil
  local binding = self._binding
  chrome.restore(winid, self.chrome_owner)
  if self:winid() ~= winid or not rawequal(self._binding, binding) then
    return false
  end
  release_options(self, winid)
  if self:winid() ~= winid or not rawequal(self._binding, binding) then
    return false
  end
  adopt_redirect(self, api.nvim_win_get_buf(winid))
  return true
end

function Win:_observe_buffer()
  if self:_sync_buffer() and self.style.on_buf_change then
    self.style.on_buf_change(self)
  end
end

-- Both layouts and standalone floats coalesce the same editor events. A
-- topology-only notification must not apply an unrelated, silent screen resize.
function M._watch_geometry(group, tab, relevant, update, sync_enter, anchor)
  local force, measure = false, false
  local row, status = style._tabline_rows(), vim.o.laststatus
  local scoped = api.nvim_get_option_info2("cmdheight", {}).scope == "tab"
  local function tab_height()
    if scoped and api.nvim_tabpage_is_valid(tab) then
      return api.nvim_get_option_value("cmdheight", { tab = tab })
    end
  end
  local height, bottom = tab_height(), style._status_rows(tab)
  local anchor_win, anchor_width, anchor_height
  local function anchor_changed()
    if not anchor then
      return false
    end
    local id = anchor()
    if not valid_win(id) or api.nvim_win_get_tabpage(id) ~= tab then
      id = nil
    end
    local width = id and api.nvim_win_get_width(id)
    local rows = id and api.nvim_win_get_height(id)
    local changed = id ~= anchor_win or width ~= anchor_width or rows ~= anchor_height
    anchor_win, anchor_width, anchor_height = id, width, rows
    return changed
  end
  anchor_changed()
  local pending = guard.coalesce(function()
    row, status = style._tabline_rows(), vim.o.laststatus
    height, bottom = tab_height(), style._status_rows(tab)
    local full, recheck = force, anchor_changed() or measure
    force, measure = false, false
    -- Lost tabs still need the owner's external-close reconciliation.
    update(full, recheck)
  end)
  -- A non-nested redirect can skip both tab events. On 0.12 remember the
  -- value at real foreground events, never inside a later nvim_win_call.
  local sample
  if not scoped then
    local active
    function sample(ev)
      local current = tab == api.nvim_get_current_tabpage()
      if
        current
        and (not active or pending.cmdheight ~= vim.o.cmdheight)
        and not style._win_call_thread()
      then
        pending.cmdheight = vim.o.cmdheight
        measure = measure or ev ~= nil
        if ev and ev.event == "SafeState" then
          pending.trigger()
        end
      end
      active = current and (not ev or ev.event ~= "TabLeave")
    end
    sample()
    api.nvim_create_autocmd({ "TabLeave", "TabEnter" }, { group = group, callback = sample })
    api.nvim_create_autocmd(
      "OptionSet",
      { group = group, pattern = "cmdheight", callback = sample }
    )
  end
  -- A non-nested callback can change reserved rows or an anchor's size
  -- without delivering window events. Ignore steady state.
  api.nvim_create_autocmd("SafeState", {
    group = group,
    callback = function(ev)
      if sample then
        sample(ev)
      end
      local resized_anchor = anchor_changed()
      measure = measure or resized_anchor
      -- laststatus=1 can gain or lose a row with no option change.
      if
        resized_anchor
        or row ~= style._tabline_rows()
        or status ~= vim.o.laststatus
        or height ~= tab_height()
        or bottom ~= style._status_rows(tab)
      then
        pending.trigger()
      end
    end,
  })
  api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "cmdheight", "laststatus", "showtabline" },
    callback = pending.trigger,
  })
  api.nvim_create_autocmd({ "WinNew", "WinClosed", "TabNew", "TabClosed", "CmdlineLeave" }, {
    group = group,
    callback = pending.trigger,
  })
  api.nvim_create_autocmd({ "VimResized", "WinResized", "TabEnter" }, {
    group = group,
    callback = function(ev)
      if ev.event == "VimResized" then
        force = true
      elseif ev.event == "TabEnter" then
        measure = measure or tab == api.nvim_get_current_tabpage()
      else
        for _, id in ipairs(vim.list_extend({}, vim.v.event.windows or {})) do
          if relevant(id) then
            measure = true
            break
          end
        end
      end
      pending.trigger()
      if sync_enter and ev.event == "TabEnter" and tab == api.nvim_get_current_tabpage() then
        -- The stored configuration can be correct while the native window
        -- is still clamped to the command area of the tab we just left.
        pending.flush()
      end
    end,
  })
  return pending
end

local function watch_float(self, id)
  local tab = api.nvim_win_get_tabpage(id)
  local function relative_anchor()
    if self.style.relative == "win" and self.origin then
      return popup_anchor(self.style, self.origin)
    end
  end
  self.resize_update = M._watch_geometry(self.augroup, tab, function(changed)
    return changed == id or changed == relative_anchor()
  end, function(force, measure)
    if
      self:winid() ~= id
      or not self:is_open()
      or self.closing
      or self.retiring
      or not api.nvim_tabpage_is_valid(tab)
    then
      return
    end
    local old = self.editor_rect
    local rect = style._editor_rect(tab, old, self.resize_update)
    if not (force or measure or rect.row ~= old.row or rect.reserved ~= old.reserved) then
      return
    end
    local geo, anchor = popup_geometry(self, self.style, self.origin, tab)
    if not geo.fits then
      return
    end
    local cfg, desired = api.nvim_win_get_config(id), geo.config
    -- Fit rescue toggles the entire border. Remeasuring Neovim's expanded
    -- glyphs would mistake a named border for a wider one at ambiwidth=double.
    local borderless = cfg.border == "none"
    if
      cfg.width ~= desired.width
      or cfg.height ~= desired.height
      or api.nvim_win_get_width(id) ~= desired.width
      or api.nvim_win_get_height(id) ~= desired.height
      or cfg.row ~= desired.row
      or cfg.col ~= desired.col
      or borderless ~= (desired.border == "none")
    then
      -- Changing the height can scroll even an unfocused float by a row.
      local buffer = api.nvim_win_get_buf(id)
      local view = cfg.height ~= desired.height and api.nvim_win_call(id, vim.fn.winsaveview)
      chrome._prepare_resize(self, cfg, desired)
      configure_float(id, desired, anchor)
      if view and self:winid() == id and api.nvim_win_get_buf(id) == buffer then
        api.nvim_win_call(id, function()
          vim.fn.winrestview(view)
        end)
      end
      chrome._refresh(self)
    end
  end, true, relative_anchor)
end

-- A host callback can suppress WinClosed. Check again after later User
-- handlers and at the next safe point without polling or forcing a redraw.
function M._watch_close(group, check)
  local pending = false
  api.nvim_create_autocmd({ "User", "SafeState" }, {
    group = group,
    callback = function(ev)
      if ev.event == "SafeState" then
        check()
      elseif not pending then
        pending = true
        vim.schedule(function()
          pending = false
          check()
        end)
      end
    end,
  })
end

local function reconcile_close(self, id)
  if
    id
    and self._winid == id
    and not valid_win(id)
    and not (
      self.layout_managed
      or self.modal_close
      or self.opening
      or self.closing
      or self.retiring
    )
  then
    -- Focus has already moved. A late observation cannot claim it back.
    finish_external_close(self, id, { focused = false })
  end
end

local function watch_window(self, winid)
  self.augroup = api.nvim_create_augroup("DevonWin" .. winid, { clear = false })
  if self.reflow_width then
    self.stop_reflow = M._watch_width(self.augroup, winid, self.reflow_width)
    self.reflow_width(buf._text_width(winid))
  end
  if not self.layout_managed then
    M._watch_close(self.augroup, function()
      reconcile_close(self, winid)
    end)
  end
  if self.mode == "float" and not self.layout_managed then
    watch_float(self, winid)
  elseif self.mode == "split" and not self.layout_managed then
    api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
      group = self.augroup,
      callback = function(ev)
        if ev.event == "VimResized" or vim.tbl_contains(vim.v.event.windows or {}, winid) then
          chrome._resize_split(self, winid)
        end
      end,
    })
  end
  buf._track_window(winid, function(bufnr)
    return self._bufnr == bufnr or self.swapping == bufnr or self.retiring == true
  end)
  self.focus_update = guard.coalesce(function()
    if self:winid() ~= winid or self.swapping or self.closing or self.retiring then
      return
    end
    self:_observe_buffer()
    if self:winid() ~= winid then
      return
    end
    if vim.fn.state("x") == "" then
      resume_options(self, winid)
    end
    if self:is_open() and api.nvim_win_get_buf(winid) == self._bufnr then
      chrome.set_focus(self, api.nvim_get_current_win() == winid)
    end
  end)
  api.nvim_create_autocmd("OptionSet", {
    group = self.augroup,
    callback = function(ev)
      local name = ev.match
      if
        api.nvim_get_current_win() == winid
        and vim.v.option_command ~= "setglobal"
        and self.writing_option ~= name
        and not chrome._writing_option(winid, name)
      then
        self.applied_options[name] = nil
        if self.leaving_options then
          self.leaving_options.options[name] = nil
        end
      end
    end,
  })
  -- External BufLeave and WinClosed precede Neovim's last cursor update.
  local function preserve_mark(b)
    if self._borrowed_bufnr == b then
      local restore = buf._save_borrowed_mark(b)
      if restore then
        vim.schedule(function()
          if not valid_win(winid) or api.nvim_win_get_buf(winid) ~= b then
            restore()
          end
        end)
      end
    end
  end
  api.nvim_create_autocmd("BufLeave", {
    group = self.augroup,
    callback = function(ev)
      if
        api.nvim_get_current_win() == winid
        and ev.buf == self._bufnr
        and api.nvim_win_get_buf(winid) == ev.buf
        and not (self.swapping or self.closing or self.leaving_options)
      then
        preserve_mark(ev.buf)
        -- Neovim caches the outgoing buffer's options before BufWinLeave.
        local view, tick = vim.fn.winsaveview(), api.nvim_buf_get_changedtick(ev.buf)
        local resume_chrome = chrome._suspend_options(winid, self.chrome_owner)
        local options = release_options(self, winid)
        self.leaving_options =
          { options = options, resume_chrome = resume_chrome, view = view, tick = tick }
        self.focus_update.trigger()
      end
    end,
  })
  api.nvim_create_autocmd({ "WinEnter", "WinLeave" }, {
    group = self.augroup,
    callback = function(ev)
      if api.nvim_get_current_win() == winid and not self.swapping then
        if ev.event == "WinLeave" then
          -- The window kept its buffer when focus moved to another split.
          resume_options(self, winid)
        end
        if self.state == "open" then
          self.focus_update.trigger()
        end
      end
    end,
  })
  local function observe()
    if self._winid == winid and not (self.swapping or self.closing or self.retiring) then
      self:_observe_buffer()
      if self.focus_update and api.nvim_get_current_win() == winid then
        self.focus_update.trigger()
      end
    end
  end
  local function watch_buf_win_enter()
    return api.nvim_create_autocmd("BufWinEnter", {
      group = self.augroup,
      callback = function()
        observe()
        -- Reconcile if a later BufEnter-installed non-nested BufWinEnter redirected this window.
        vim.schedule(observe)
      end,
    })
  end
  local buf_win_enter = watch_buf_win_enter()
  api.nvim_create_autocmd("BufEnter", {
    group = self.augroup,
    callback = function()
      if api.nvim_get_current_win() == winid and not (self.swapping or self.retiring) then
        -- BufEnter runs first. Move our observer after any caller BufWinEnter hooks
        -- so it can see the final buffer even when a redirect suppresses nested events.
        api.nvim_del_autocmd(buf_win_enter)
        buf_win_enter = watch_buf_win_enter()
      end
      observe()
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = self.augroup,
    callback = function(ev)
      if tonumber(ev.match) ~= winid or self._winid ~= winid then
        return
      end
      preserve_mark(ev.buf)
      finish_external_close(self, winid)
    end,
  })
  if self.modal_close then
    self.modal_close.watch_events(self.augroup)
  end
end

local function read_pin(winid)
  return pcall(function()
    return vim.wo[winid].winfixbuf
  end)
end

local function write_pin(winid, pinned)
  return pcall(function()
    vim.wo[winid].winfixbuf = pinned
  end)
end

local function swap_buffer(self, winid, binding)
  local previous = api.nvim_win_get_buf(winid)
  local pin_ok, pinned = read_pin(winid)
  local saved = self.applied_options.winfixbuf
  local devon_pinned = saved
    and saved.written
    and self.role ~= "code"
    and self.style.win_opts ~= "inherit"
    and previous == self._bufnr
  if not pin_ok or (pinned and not devon_pinned) then
    return false
  end
  claim_borrow(self, binding)
  if pinned and not pcall(set_local_option, self, winid, "winfixbuf", false) then
    return false
  end

  self.leaving_options = nil
  if binding.preserve_chrome then
    -- A prompt borrows the same frame. Keep the last writes for both native
    -- surfaces so reattaching can distinguish subsequent host edits.
    chrome._suspend_options(winid, self.chrome_owner)
  else
    chrome.restore(winid, self.chrome_owner)
  end
  release_options(self, winid, true)
  if self._winid ~= winid or not valid_win(winid) or api.nvim_win_get_buf(winid) ~= previous then
    return false
  end
  if self.mode == "float" and not binding.preserve_chrome then
    clear_surfaces(winid)
  end

  local ok = buf._retain_buffer(previous, api.nvim_win_set_buf, winid, binding.bufnr)
  if self._winid ~= winid or not valid_win(winid) then
    return false
  end
  local actual = api.nvim_win_get_buf(winid)
  local record = buf.record(actual)
  if ok and actual == binding.bufnr then
    if record and record.mode == "borrowed_readonly" and binding.attachment ~= record.mode then
      binding.attachment, binding.role = record.mode, "code"
      claim_borrow(self, binding)
    end
    activate_binding(self, binding)
    apply_options(self, resolve_options(self))
    if self:is_open() and self.role ~= "code" then
      apply_chrome(self, binding.preserve_chrome)
    end
    return true
  end

  if
    actual == previous
    and actual == self._bufnr
    and not (record and record.mode == "borrowed_readonly" and self.role ~= "code")
  then
    local win_opts = resolve_options(self)
    if win_opts ~= "inherit" then
      win_opts.winfixbuf = pinned
    end
    apply_options(self, win_opts)
    if self:is_open() then
      apply_chrome(self, binding.preserve_chrome)
    end
  else
    adopt_redirect(self, actual)
  end
  return false
end

local function bind_window(self, winid, binding)
  local acquired = not self.layout_managed and buf._reserve_display(self, binding.bufnr)
  self.swapping = binding.bufnr
  local ok, result = pcall(swap_buffer, self, winid, binding)
  self.swapping = nil
  discard_borrow(binding)
  if not ok then
    if acquired and self.display_holds then
      pcall(buf._sync_displays, self, self._bufnr)
    end
    error(result, 0)
  end
  if not result then
    self:_sync_buffer(true)
    if acquired and self.display_holds then
      buf._sync_displays(self, self._bufnr)
    end
  end
  return result
end

local function fixed_frame(node, axis)
  local kind, children = node[1], node[2]
  if kind == "leaf" then
    return vim.wo[children][axis == "row" and "winfixwidth" or "winfixheight"]
  end
  -- Children split along this axis must all be fixed. Across it, one fixes their shared size.
  local all = kind == axis
  for _, child in ipairs(children) do
    if fixed_frame(child, axis) ~= all then
      return not all
    end
  end
  return all
end

local function close_split_frame(kind, siblings, index)
  local prefer_previous = kind == "row" and vim.o.splitright or kind == "col" and vim.o.splitbelow
  local step = prefer_previous and -1 or 1
  local preferred, other = siblings[index + step], siblings[index - step]
  local frame = preferred or other
  if not fixed_frame(frame, kind) then
    return frame
  end
  if preferred and other and not fixed_frame(other, kind) then
    return other
  end
  if frame[1] == "leaf" then
    -- Native split closure looks outward for a resizable sibling of a fixed leaf.
    for distance = 2, math.max(index - 1, #siblings - index) do
      local previous, following = siblings[index - distance], siblings[index + distance]
      if previous and not fixed_frame(previous, kind) then
        return previous
      end
      if following and following[1] == "leaf" and not fixed_frame(following, kind) then
        return following
      end
    end
  end
  return frame
end

local function close_tab_fallback(tabnr)
  local tabs = api.nvim_list_tabpages()
  local opts = vim.split(vim.o.tabclose, ",", { trimempty = true })
  local alternate = vim.fn.tabpagenr("#")
  local next_tab = vim.tbl_contains(opts, "uselast") and alternate ~= tabnr and tabs[alternate]
    or vim.tbl_contains(opts, "left") and tabs[tabnr - 1]
    or tabs[tabnr + 1]
    or tabs[tabnr - 1]
  return next_tab and api.nvim_tabpage_get_win(next_tab)
end

local function split_close_fallback(winid, tabpage)
  local tabnr = api.nvim_tabpage_get_number(tabpage)
  local kind, siblings, index = split_parent(vim.fn.winlayout(tabnr), winid)
  if not kind then
    return close_tab_fallback(tabnr)
  end
  local fallback = edge_window(close_split_frame(kind, siblings, index), false)
  local function auxiliary(id)
    return vim.wo[id].previewwindow or vim.bo[api.nvim_win_get_buf(id)].buftype == "quickfix"
  end
  if auxiliary(fallback) then
    local wins = ordinary_windows(tabpage)
    local start = vim.fn.index(wins, fallback)
    for offset = 1, #wins - 1 do
      local candidate = wins[(start + offset) % #wins + 1]
      if candidate ~= winid and not auxiliary(candidate) then
        return candidate
      end
    end
  end
  return fallback
end

local function float_close_fallback(winid)
  local alternate = vim.fn.win_getid(vim.fn.winnr("#"))
  return alternate ~= winid and valid_win(alternate) and alternate
    or ordinary_window(api.nvim_win_get_tabpage(winid), winid)
end

function M._close_focus_snapshot(winid, observe_enter)
  local snapshot = { focused = api.nvim_get_current_win() == winid, observe_enter = observe_enter }
  if snapshot.focused then
    if is_ordinary(winid) then
      snapshot.fallback = split_close_fallback(winid, api.nvim_win_get_tabpage(winid))
    else
      snapshot.fallback = float_close_fallback(winid)
    end
  end
  return snapshot
end

function M._observe_close_enter(snapshot, winid, event)
  local current = api.nvim_get_current_win()
  snapshot.redirected = snapshot.redirected
    or snapshot.entered ~= nil
    or valid_win(winid)
    or event.buf ~= api.nvim_get_current_buf()
    or (snapshot.fallback and current ~= snapshot.fallback)
  snapshot.entered = current
end

function M._can_restore_after_close(snapshot)
  if not snapshot or not snapshot.focused then
    return false
  end
  local current = api.nvim_get_current_win()
  if snapshot.observe_enter then
    return not snapshot.redirected and snapshot.entered == current
  end
  return snapshot.fallback == current
end

finish_external_close = function(self, winid, focus_snapshot)
  local origin = self.origin
  local on_close = self.style.on_close
  local modal = self.modal_close ~= nil
  local focus = focus_snapshot or M._close_focus_snapshot(winid, true)
  local observer
  if origin and focus.focused and not focus_snapshot then
    observer = api.nvim_create_autocmd("WinEnter", {
      callback = function(ev)
        M._observe_close_enter(focus, winid, ev)
      end,
    })
  end

  local ok, err = release_window(self, winid)
  finish_close(self)
  local function complete()
    if observer then
      pcall(api.nvim_del_autocmd, observer)
    end
    if M._can_restore_after_close(focus) then
      restore_focus(origin, winid)
    end
    if on_close then
      if modal then
        on_close(focus.focused)
      else
        on_close()
      end
    end
  end
  if focus_snapshot then
    complete()
  elseif observer or on_close then
    -- WinClosed runs before the native focus transition finishes.
    vim.schedule(complete)
  end
  if not ok then
    error(err, 0)
  end
end

function Win:_reconcile_modal_close()
  local watch = self.modal_close
  if watch and not valid_win(self._winid) then
    watch.check()
    return true
  end
  return false
end

-- An owned modal buffer is wiped when its last window closes, even when the
-- host suppresses nested autocmds. The native Lua detach notification still runs.
function Win:_watch_modal_close(bufnr, on_lost)
  local winid = assert(self:winid())
  local record = buf.record(bufnr)
  assert(self.mode == "float" and self._bufnr == bufnr and record and record.owned)
  local owner = self.style.owner_win
  local watch = { window = self, bufnr = bufnr, on_lost = on_lost }
  self.modal_close = watch
  local function lost_binding()
    return api.nvim_win_get_buf(winid) ~= bufnr or not valid_win(owner)
  end
  local function snapshot_focus()
    watch.focus = M._close_focus_snapshot(winid)
  end
  local pending
  function watch.check()
    if pending then
      return
    end
    pending = true
    vim.schedule(function()
      pending = nil
      if not watch.window then
        return
      end
      if not valid_win(winid) then
        finish_external_close(watch.window, winid, watch.focus)
      elseif lost_binding() then
        watch.on_lost()
      end
    end)
  end
  function watch.watch_events(group)
    api.nvim_create_autocmd("WinEnter", { group = group, callback = snapshot_focus })
    api.nvim_create_autocmd({ "User", "SafeState" }, {
      group = group,
      callback = function(event)
        -- A later User handler can close the owner or rebind this float
        -- without nested events. Shared scratches also defer native detach.
        if event.event == "User" then
          if valid_win(winid) and #vim.fn.win_findbuf(bufnr) >= 2 then
            snapshot_focus()
          end
        elseif valid_win(winid) and not lost_binding() then
          return
        end
        watch.check()
      end,
    })
  end
  snapshot_focus()
  watch.watch_events(self.augroup)
  assert(
    api.nvim_buf_attach(bufnr, false, {
      on_detach = function()
        local window = watch.window
        if not window or window.closing then
          return
        end
        snapshot_focus()
        watch.check()
      end,
    }),
    "could not watch the modal buffer"
  )
  vim.bo[bufnr].bufhidden = "wipe"
end

local function close_native(winid, bufnr, origin)
  if winid ~= api.nvim_get_current_win() or not origin or not valid_win(origin.winid) then
    return buf._retain_buffer(bufnr, api.nvim_win_close, winid, true)
  end

  local split = is_ordinary(winid)
  local fallback
  if not split then
    -- Float closure returns to the alternate window, or the first ordinary window.
    fallback = float_close_fallback(winid)
  end
  local entered, redirected
  local observer = api.nvim_create_autocmd("WinEnter", {
    callback = function(ev)
      redirected = redirected or entered ~= nil or ev.buf ~= api.nvim_get_current_buf()
      entered = api.nvim_get_current_win()
    end,
  })
  local closing_observer, closing_current
  local ran, ok, err = pcall(buf._retain_buffer, bufnr, function()
    closing_current = winid == api.nvim_get_current_win()
    if split and closing_current then
      closing_observer = api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(winid),
        once = true,
        callback = function()
          -- Earlier handlers can change split preferences or rearrange the tab.
          fallback = split_close_fallback(winid, api.nvim_win_get_tabpage(winid))
        end,
      })
    end
    api.nvim_win_close(winid, true)
  end)
  pcall(api.nvim_del_autocmd, observer)
  if closing_observer then
    pcall(api.nvim_del_autocmd, closing_observer)
  end
  if not ran then
    return false, ok
  end
  -- A non-nested WinEnter handler can redirect to another window on the same buffer.
  local current = api.nvim_get_current_win()
  return ok,
    err,
    closing_current
      and not redirected
      and (not entered or current == entered)
      and (not fallback or current == fallback)
end

local function hand_back_window(winid, bufnr, blank)
  local pin_ok, pinned = read_pin(winid)
  if not pin_ok then
    return false, pinned
  end
  if pinned then
    local released, err = write_pin(winid, false)
    if not released then
      return false, err
    end
  end
  local ok, err = buf._retain_buffer(bufnr, api.nvim_win_set_buf, winid, blank)
  if pinned and valid_win(winid) then
    write_pin(winid, true)
  end
  if ok and valid_win(winid) and api.nvim_win_get_buf(winid) == bufnr then
    return false, "could not release the Devon window buffer"
  end
  return ok, err
end

local function close_last_window(winid, bufnr, origin)
  local blank = api.nvim_create_buf(true, false)
  local config = { split = "below", win = winid, noautocmd = true }
  local opened, replacement = pcall(api.nvim_open_win, blank, false, config)
  if not opened and tostring(replacement):find("E36:", 1, true) then
    config.split = "right"
    opened, replacement = pcall(api.nvim_open_win, blank, false, config)
  end

  local ok, err, restore
  if opened then
    ok, err, restore = close_native(winid, bufnr, origin)
    if ok or not valid_win(winid) then
      return ok, err, restore
    end
    pcall(api.nvim_win_close, replacement, true)
  elseif tostring(replacement):find("E36:", 1, true) then
    ok, err = hand_back_window(winid, bufnr, blank)
  else
    ok, err = false, replacement
  end
  if #vim.fn.win_findbuf(blank) == 0 then
    pcall(api.nvim_buf_delete, blank, { force = true })
  end
  return ok, err
end

local function close_window(self)
  local winid, origin = self._winid, self.origin
  local restore
  local released, release_error = release_window(self, winid)
  if not released then
    error(release_error, 0)
  end
  -- A host may have reused the float for another buffer before cancellation.
  -- Release our observers and options, leaving the new binding in place.
  if
    valid_win(winid)
    and (not self.modal_close or api.nvim_win_get_buf(winid) == self.modal_close.bufnr)
  then
    local bufnr, tabpage = api.nvim_win_get_buf(winid), api.nvim_win_get_tabpage(winid)
    local ok, err
    if
      is_ordinary(winid)
      and #api.nvim_list_tabpages() == 1
      and #ordinary_windows(tabpage) == 1
    then
      ok, err, restore = close_last_window(winid, bufnr, origin)
    else
      ok, err, restore = close_native(winid, bufnr, origin)
    end
    if not ok and valid_win(winid) then
      watch_window(self, winid)
      if api.nvim_win_get_buf(winid) == self._bufnr then
        apply_options(self, resolve_options(self))
        if self:is_open() then
          apply_chrome(self)
        end
      end
      error(err, 0)
    end
  end
  finish_close(self)
  if restore then
    restore_focus(origin, winid)
  end
end

-- BufNew and FileType can close a window or layout before the allocator
-- returns its buffer. Defer that disposal until all claims are reachable.
function M._construct(self, initialize)
  local creating = true
  self.registry_id = guard.register_instance({
    client = self.client,
    owned_scratch = false,
    destroy = function()
      if creating then
        self.destroy_requested = true
        return false
      end
      self:destroy()
      return self.state == "destroyed"
    end,
  })
  local ok, err = pcall(initialize, function(opts)
    guard._set_owned_scratch(self.registry_id, true)
    return buf.create_scratch(opts)
  end)
  creating = false
  if not ok then
    pcall(self.destroy, self)
    error(err, 0)
  end
  if self.destroy_requested then
    self:destroy()
    error("construction cancelled by close_all")
  end
  guard._set_owned_scratch(self.registry_id, self.owned_scratch)
end

---@param mode "float" | "split"
---@param opts? DevonWindowOpts
---@return DevonWin
function M.new(mode, opts)
  assert(mode == "float" or mode == "split", "invalid DevonWin mode")
  opts = opts or {}
  local base_role = opts.role or "panel"
  local attachment = opts.attachment
  local self = setmetatable({
    mode = mode,
    state = "closed",
    layout_managed = opts._layout_managed,
    base_role = base_role,
    client = opts.client,
    style = vim.tbl_extend("force", {}, opts),
    -- The façade supplies host defaults through this table.
    setup_opts = opts.setup_opts,
    chrome_owner = {},
    chrome_slots = { left = opts.title, center = opts.center, right = opts.footer },
    applied_options = {},
  }, Win)
  M._construct(self, function(scratch)
    if opts.bufnr == nil then
      attachment = attachment or "owned_display"
      self._bufnr = scratch({
        _owner = self,
        role = base_role,
        client = opts.client,
        attachment = attachment,
        filetype = opts.filetype,
      })
      -- Buffer swaps preserve the constructor's scratch allocation for disposal.
      self.owned_bufnr = self._bufnr
    else
      self._bufnr = assert(buffer_number(opts.bufnr), "invalid buffer number")
      self._prompt_reservation = opts._prompt_reservation
      buf._check_binding(self._bufnr, self._prompt_reservation)
      attachment = attachment_mode(self._bufnr, attachment, base_role)
      if not self.layout_managed then
        buf._sync_displays(self, self._bufnr)
      end
    end
    self.attachment = attachment
    self.role = attachment == "borrowed_readonly" and "code" or base_role
    self.owned_scratch = self.owned_bufnr ~= nil or self.display_holds ~= nil
  end)
  return self
end

---@param opts? DevonWindowOpts
---@return DevonWin
function M.popup(opts)
  return M.new("float", opts)
end

---@param opts? DevonWindowOpts
---@return DevonWin
function M.split(opts)
  return M.new("split", opts)
end

function Win:winid()
  local winid = self._winid
  if (self.state == "open" or self.state == "hidden") and valid_win(winid) then
    return winid
  end
end

function Win:is_open()
  return self.state == "open" and valid_win(self._winid)
end

function Win:bufnr()
  if not vim.in_fast_event() then
    self:_observe_buffer()
  end
  return self._bufnr
end

local function open_native(self, geo, anchor)
  local enter = self.style.enter ~= false
  if self.mode == "split" then
    return api.nvim_open_win(self._bufnr, enter, {
      split = geo.position,
      win = anchor,
      width = geo.width,
      height = geo.height,
    })
  end
  local tabpage = self.style.tabpage
  local context = geo.config.relative == "cursor" and anchor
    or (tabpage and tabpage ~= api.nvim_get_current_tabpage() and api.nvim_tabpage_get_win(tabpage))
  if context and context ~= api.nvim_get_current_win() then
    -- Use the target tab as temporary context without entering it in the UI.
    local winid = api.nvim_win_call(context, function()
      return api.nvim_open_win(self._bufnr, false, geo.config)
    end)
    if enter and valid_win(winid) then
      api.nvim_set_current_win(winid)
    end
    return winid
  end
  return api.nvim_open_win(self._bufnr, enter, geo.config)
end

---@param cfg? { tabpage?: integer, enter?: boolean } Options for opening a closed float.
function Win:open(cfg)
  reconcile_close(self, self._winid)
  assert(self.state ~= "destroyed", "cannot open destroyed DevonWin")
  if self.opening or self.closing or self.destroying or self.destroy_requested then
    return nil
  end
  if self:is_open() then
    return self._winid
  end
  if self.state == "hidden" then
    return self:show() and self._winid or nil
  end
  if cfg then
    self:update(cfg)
  else
    self.style.win_opts = canonical_win_opts(self.style.win_opts)
  end

  local current = api.nvim_get_current_win()
  local origin = {
    tabpage = api.nvim_get_current_tabpage(),
    winid = current,
    zindex = api.nvim_win_get_config(current).zindex,
  }
  local geo, anchor
  if self.mode == "float" then
    local tabpage = self.style.tabpage
    validate_tabpage(tabpage)
    if tabpage and tabpage ~= origin.tabpage then
      origin.anchor_win = api.nvim_tabpage_get_win(tabpage)
    end
    geo, anchor = popup_geometry(self, self.style, origin)
  else
    anchor = anchor_window(self.style) or 0
    if anchor == 0 and not is_ordinary(current) then
      anchor = edge_window(vim.fn.winlayout(), true)
    end
    origin.anchor_win = anchor == 0 and current or anchor
    geo = split_geometry(self, self.style, anchor)
  end
  if not geo.fits then
    return nil
  end

  assert(buffer_number(self._bufnr), "invalid buffer number")
  local binding =
    requested_binding(self, self._bufnr, { attachment = self.attachment, role = self.role })
  self.opening = true
  local opened, winid = pcall(function()
    claim_borrow(self, binding)
    return open_native(self, geo, anchor)
  end)
  self.opening = nil
  if not opened then
    discard_borrow(binding)
    error(winid, 0)
  end
  if not valid_win(winid) then
    discard_borrow(binding)
    return nil
  end
  if self.state == "destroyed" then
    pcall(buf._retain_buffer, api.nvim_win_get_buf(winid), api.nvim_win_close, winid, true)
    discard_borrow(binding)
    return nil
  end
  self._winid, self.origin = winid, origin
  self.state = "open"
  local ok, err = pcall(function()
    watch_window(self, winid)
    local actual = api.nvim_win_get_buf(winid)
    local record = buf.record(actual)
    if
      actual ~= binding.bufnr
      or (record and record.mode == "borrowed_readonly" and binding.attachment ~= record.mode)
    then
      adopt_redirect(self, actual)
    else
      activate_binding(self, binding)
      apply_options(self, geo.win_opts)
      apply_chrome(self)
    end
  end)
  discard_borrow(binding)
  if not ok then
    pcall(close_window, self)
    error(err, 0)
  end
  return self:is_open() and self._winid or nil
end

function Win:hide()
  local winid = self:winid()
  if not winid or self.closing then
    return false
  end
  if self.state == "hidden" then
    return true
  end

  local config, parked
  local tabpage = api.nvim_win_get_tabpage(winid)
  if self.mode == "split" then
    local sibling = ordinary_window(tabpage, winid)
    if not sibling then
      return false
    end
    local preferred = self.style.position or "below"
    local anchor, direction = split_neighbor(winid, tabpage, preferred, self.origin.anchor_win)
    anchor, direction = anchor or sibling, direction or preferred
    local size = split_axis(direction) == "width" and api.nvim_win_get_width(winid)
      or api.nvim_win_get_height(winid)
    parked = { anchor_win = anchor, direction = direction, size = size, tabpage = tabpage }
    config = {
      relative = "editor",
      row = 0,
      col = 0,
      width = 1,
      height = 1,
      border = "none",
      focusable = false,
      hide = true,
    }
    if api.nvim_get_current_win() == winid then
      api.nvim_set_current_win(anchor)
    end
  else
    config = { hide = true }
    if api.nvim_get_current_win() == winid and not restore_focus(self.origin, winid) then
      local fallback = ordinary_window(tabpage)
      if fallback then
        api.nvim_set_current_win(fallback)
      end
    end
  end
  if not self:is_open() or self._winid ~= winid then
    return false
  end
  chrome.restore(winid, self.chrome_owner)
  if not pcall(api.nvim_win_set_config, winid, config) or not valid_win(winid) then
    if self:is_open() then
      apply_chrome(self)
    end
    return false
  end
  self.state, self.parked_split = "hidden", parked
  return true
end

local function show_split(self, winid)
  local parked = self.parked_split
  if not parked or not api.nvim_tabpage_is_valid(parked.tabpage) then
    return false
  end
  local anchor = parked.anchor_win
  if not is_ordinary(anchor) or api.nvim_win_get_tabpage(anchor) ~= parked.tabpage then
    anchor = ordinary_window(parked.tabpage)
  end
  if not anchor then
    return false
  end
  local axis = split_axis(parked.direction)
  local geo = split_geometry(
    self,
    vim.tbl_extend("force", self.style, {
      position = parked.direction,
      [axis] = parked.size_override or parked.size,
    }),
    anchor
  )
  if not geo.fits then
    return false
  end
  local ok = pcall(api.nvim_win_set_config, winid, {
    split = parked.direction,
    win = anchor,
    width = geo.width,
    height = geo.height,
    hide = false,
    focusable = true,
  })
  if ok and self.origin then
    self.origin.anchor_win = anchor
  end
  return ok
end

function Win:show()
  local winid = self:winid()
  if not winid or self.closing then
    return false
  end
  if self.state == "open" then
    return true
  end
  local ok
  if self.mode == "float" then
    local geo, anchor = popup_geometry(self, self.style, self.origin)
    if not geo.fits then
      return false
    end
    geo.config.hide = false
    ok = pcall(configure_float, winid, geo.config, anchor)
  else
    ok = show_split(self, winid)
  end
  if not ok or not valid_win(winid) or self._winid ~= winid then
    return false
  end
  self.state, self.parked_split = "open", nil
  apply_chrome(self)
  return true
end

function Win:close()
  if self.closing or self.state == "closed" or self.state == "destroyed" then
    return
  end
  if self:_reconcile_modal_close() then
    return
  end
  self.closing = true
  local ok, err = pcall(close_window, self)
  self.closing = nil
  if ok and self.style.on_close then
    ok, err = pcall(self.style.on_close)
  end
  -- WinClosed may have requested destruction while the native window
  -- was still closing. Finish disposal even when on_close failed.
  if self.destroy_requested and self.state == "closed" then
    local disposed, failure = pcall(self.destroy, self)
    if ok and not disposed then
      error(failure, 0)
    end
  end
  if not ok then
    error(err, 0)
  end
end

local function movable_frame(frame, kind)
  -- A further split along our axis has independent internal boundaries.
  -- An orthogonal stack of leaves shares one movable edge.
  if frame[1] ~= "leaf" then
    for _, child in ipairs(frame[2]) do
      if child[1] ~= "leaf" then
        return false
      end
    end
  end
  return not fixed_frame(frame, kind)
end

local function resize_split(self, opts, changes, host)
  local winid = self._winid
  local tabpage = api.nvim_win_get_tabpage(winid)
  local anchor, direction, frame =
    split_neighbor(winid, tabpage, opts.position or "below", host or self.origin.anchor_win)
  if not anchor then
    return split_geometry(self, opts, winid)
  end
  local axis = split_axis(direction)
  local side = axis == "width"
  local get_size = side and api.nvim_win_get_width or api.nvim_win_get_height
  local current, adjacent = get_size(winid), get_size(anchor)
  local together = current + adjacent + 1
  local avail_key = "avail_" .. axis
  local geo = split_geometry(
    self,
    vim.tbl_extend("force", opts, {
      position = direction,
      [avail_key] = math.min(opts[avail_key] or together, together),
    }),
    anchor
  )
  if not geo.fits or (changes[axis] == nil and changes[avail_key] == nil) then
    return geo
  end
  local kind = side and "row" or "col"
  if not movable_frame(frame, kind) or vim.wo[winid][side and "winfixwidth" or "winfixheight"] then
    return geo
  end
  local minimum = math.max(1, side and vim.o.winminwidth or vim.o.winminheight)
  local requested = math.min(geo[axis], current + adjacent - minimum)
  if requested == current or requested < minimum then
    return geo
  end
  -- The moving edge must face the adjacent frame. The legacy setters always
  -- move the right/bottom edge first, so resize the preceding frame instead.
  if api.nvim_win_resize then
    local edge = direction == "above" and "top" or direction == "below" and "bottom" or direction
    api.nvim_win_resize(
      winid,
      side and requested or -1,
      side and -1 or requested,
      { anchor = edge }
    )
  else
    local set_size = side and api.nvim_win_set_width or api.nvim_win_set_height
    if direction == "right" or direction == "below" then
      set_size(anchor, adjacent - (requested - current))
    else
      set_size(winid, requested)
    end
  end
  return geo
end

-- Both splits share a divider. Move the outer boundary against the host
-- for the whole pair, and the internal one only for the far pane's share.
function M._resize_pair(host, axis, near, far, near_size, far_size)
  local a, b = near:winid(), far:winid()
  if not a or not b then
    return
  end
  local tab = api.nvim_win_get_tabpage(a)
  local kind, siblings, index = split_parent(vim.fn.winlayout(api.nvim_tabpage_get_number(tab)), a)
  local side = axis == "width"
  if kind ~= (side and "row" or "col") then
    return
  end
  local step = contains_window(siblings[index + 1], b) and 1 or -1
  local next_frame = siblings[index + step]
  if not next_frame or next_frame[1] ~= "leaf" or next_frame[2] ~= b then
    return
  end
  local frame = siblings[index - step]
  if contains_window(siblings[index + 2 * step], host) then
    frame, step = siblings[index + 2 * step], -step
    near, far, a, b, near_size, far_size = far, near, b, a, far_size, near_size
  elseif not contains_window(frame, host) then
    return -- A user split separates us from the host.
  end

  local size = side and api.nvim_win_get_width or api.nvim_win_get_height
  local fixed = side and "winfixwidth" or "winfixheight"
  if vim.wo[b][fixed] then
    far_size = size(b)
  end
  if vim.wo[a][fixed] then
    -- Both dividers must move together. Only transfer space between two
    -- adjacent frames without borrowing from another split or a fixed host.
    local minimum = math.max(1, side and vim.o.winminwidth or vim.o.winminheight)
    if not movable_frame(frame, kind) then
      return
    end
    local delta = math.min(far_size - size(b), size(host) - minimum)
    if delta ~= 0 then
      local function resize(id, value)
        if api.nvim_win_resize then
          api.nvim_win_resize(
            id,
            side and value or -1,
            side and -1 or value,
            { anchor = side and "left" or "top" }
          )
        else
          local set_size = side and api.nvim_win_set_width or api.nvim_win_set_height
          set_size(id, value)
        end
      end
      local saved = size(a)
      local first = step > 0 and host or b
      resize(first, size(first) + (step > 0 and -delta or delta))
      if size(a) ~= saved then
        resize(a, saved)
      end
      chrome._refresh(near)
      chrome._refresh(far)
    end
    return
  end
  local function adjust(handle, anchor, target)
    local opts = { [axis] = target }
    resize_split(handle, opts, opts, anchor)
  end
  -- Release surplus space before shrinking the group. Read back the actual
  -- size after each change because a fixed edge or minimum can clamp it.
  if size(b) > far_size then
    adjust(far, a, far_size)
  end
  local target = near_size + far_size - size(b)
  if size(a) ~= target then
    adjust(near, host, target)
  end
  if size(b) < far_size then
    adjust(far, a, far_size)
  end
  chrome._refresh(near)
  chrome._refresh(far)
end

local function update(self, cfg, automatic)
  if self.state == "destroyed" or self.closing then
    return
  end
  local opts = vim.tbl_extend("force", self.style, cfg)
  opts.win_opts = canonical_win_opts(opts.win_opts)
  if self.mode == "float" then
    validate_tabpage(opts.tabpage, self:winid())
  end
  local geo
  if self:is_open() then
    if self.mode == "float" then
      local anchor
      geo, anchor = popup_geometry(self, opts, self.origin)
      if not geo.fits then
        return
      end
      if automatic then
        chrome._prepare_resize(self, api.nvim_win_get_config(self._winid), geo.config)
      end
      configure_float(self._winid, geo.config, anchor)
    else
      geo = resize_split(self, opts, cfg)
    end
  elseif self.parked_split then
    local axis = split_axis(self.parked_split.direction)
    self.parked_split.size_override = cfg[axis] or self.parked_split.size_override
  end

  self.style = opts
  for option, slot in pairs({ title = "left", center = "center", footer = "right" }) do
    if cfg[option] ~= nil then
      self.chrome_slots[slot] = cfg[option]
    end
  end
  local winid = self:winid()
  if winid and cfg.win_opts ~= nil then
    chrome.restore(winid, self.chrome_owner)
    release_options(self, winid)
    apply_options(self, geo and geo.win_opts or resolve_options(self))
  end
  if self:is_open() then
    if automatic then
      chrome._refresh(self)
    else
      apply_chrome(self)
    end
  end
end

function Win:_resize(cfg)
  update(self, cfg, true)
end

function Win:update(cfg)
  update(self, cfg, false)
end

function Win:set_buf(bufnr, opts)
  if self.state == "destroyed" or self.closing or self.opening or self.swapping then
    return false
  end
  bufnr = buffer_number(bufnr)
  if not bufnr then
    return false
  end
  opts = opts or {}
  canonical_win_opts(opts.win_opts)
  self.style.win_opts = canonical_win_opts(self.style.win_opts)
  self:_sync_buffer()
  local binding = requested_binding(self, bufnr, opts)
  local winid = self:winid()
  if winid then
    binding.preserve_chrome = opts._preserve_chrome and self.mode == "float"
    return bind_window(self, winid, binding)
  end
  publish_binding(self, binding)
  return true
end

function Win:focus()
  if not self:is_open() then
    return false
  end
  local winid = self._winid
  return pcall(api.nvim_set_current_win, winid) and api.nvim_get_current_win() == winid
end

function Win:set_chrome(slot, fragments)
  assert(slot == "left" or slot == "center" or slot == "right", "invalid chrome slot")
  if self.state == "destroyed" then
    return
  end
  local previous = self.chrome_slots[slot]
  self.chrome_slots[slot] = fragments
  local winid = self:winid()
  if not winid or self.swapping or api.nvim_win_get_buf(winid) ~= self._bufnr then
    return
  end
  if previous ~= nil and self.role == "code" and next(self.chrome_slots) == nil then
    chrome.restore(winid, self.chrome_owner)
    clear_surfaces(winid)
  elseif self:is_open() then
    apply_chrome(self)
  end
end

function Win:scroll(delta)
  if not self:is_open() or type(delta) ~= "number" or delta % 1 ~= 0 or delta == 0 then
    return
  end
  local winid = self._winid
  local count = math.min(math.abs(delta), api.nvim_buf_line_count(api.nvim_win_get_buf(winid)))
  local key = delta > 0 and "\005" or "\025" -- <C-e> / <C-y>
  api.nvim_win_call(winid, function()
    vim.cmd.normal({ args = { count .. key }, bang = true })
  end)
end

function Win:destroy()
  if self.state == "destroyed" or self.destroying then
    return
  end
  if self.closing then
    self.destroy_requested = true
    return
  end
  self.destroy_requested = nil
  self.destroying = true
  local closed, close_error = pcall(self.close, self)
  local disposed, dispose_error = true, nil
  if self.state == "closed" then
    disposed, dispose_error = pcall(buf._sync_displays, self, nil)
    if disposed and self.owned_bufnr then
      disposed, dispose_error = pcall(buf._release_owned, self.owned_bufnr, self)
    end
    if disposed then
      guard.unregister_instance(self.registry_id)
      self.registry_id = nil
      self.state = "destroyed"
    end
  end
  self.destroying = nil
  if not closed or not disposed then
    error(not closed and close_error or dispose_error, 0)
  end
end

return M
