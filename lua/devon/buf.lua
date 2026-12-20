local M = {}
local api = vim.api

---@class BufferOwnership
---@field owned boolean
---@field mode? DevonAttachmentMode
---@field text_writer? integer
---@field writer_token? table
---@field borrow_tokens table<table, boolean>
---@field decor_ns table<integer, table<table, boolean>>
---@field role? string
---@field client? string

---@class DevonScratchOpts
---@field role? string
---@field client? string
---@field attachment? "owned_display" | "owned_editable"
---@field filetype? string
---@field listed? boolean
---@field modifiable? boolean
---@field _prompt_reservation? table

---@class DevonBufferLifetime
---@field bufnr integer
---@field key string
---@field owners table<table,boolean>

---@type table<integer, DevonBufferLifetime>
local lifetimes = setmetatable({}, { __mode = "v" })
local marker

---@type table<integer, { record?: BufferOwnership, wipeout: integer, lifetime: DevonBufferLifetime, holders?: table<table,boolean>, prompt_reservation?: table }>
local tracked = {}
local attaching
local allocating
local scratch_id = 0
local borrow_guard_ns

---@type table<integer, fun(bufnr: integer): boolean>
local window_bindings = {}

local function is_positive_integer(value)
  return type(value) == "number" and value > 0 and value < math.huge and value == math.floor(value)
end

-- Neovim can reuse the initial buffer number without invalidating the handle.
-- Its local variables survive a rename or a veto, but not this replacement,
-- even with :noautocmd. Pending readers need identity before a writer exists.
---@param lifetime DevonBufferLifetime
function M._same_buffer(lifetime)
  local b = lifetime.bufnr
  return lifetimes[b] == lifetime and api.nvim_buf_is_valid(b) and vim.b[b][lifetime.key] == marker
end

---@return DevonBufferLifetime
function M._pin_buffer(bufnr, owner)
  local lifetime = lifetimes[bufnr]
  if not lifetime or not M._same_buffer(lifetime) then
    -- Unmounted widgets may be collected without an explicit destroy.
    -- Reuse our own marker, never a variable supplied by the caller.
    marker = marker or ("devon:%s"):format(vim.uv.hrtime())
    local vars, key = vim.b[bufnr], "_devon_buffer"
    while vars[key] ~= nil and vars[key] ~= marker do
      key = key .. "_"
    end
    vars[key] = marker
    lifetime = { bufnr = bufnr, key = key, owners = setmetatable({}, { __mode = "k" }) }
    lifetimes[bufnr] = lifetime
  end
  lifetime.owners[owner] = true
  return lifetime
end

---@param lifetime DevonBufferLifetime
function M._unpin_buffer(lifetime, owner)
  lifetime.owners[owner] = nil
  if not next(lifetime.owners) and M._same_buffer(lifetime) then
    lifetimes[lifetime.bufnr] = nil
    vim.b[lifetime.bufnr][lifetime.key] = nil
  end
end

local function untrack(bufnr)
  local entry = tracked[bufnr]
  if entry then
    tracked[bufnr] = nil
    pcall(api.nvim_del_autocmd, entry.wipeout)
    M._unpin_buffer(entry.lifetime, entry)
  end
end

local function live_entry(bufnr)
  local entry = tracked[bufnr]
  if entry and M._same_buffer(entry.lifetime) then
    return entry
  end
end

local function resolve_bufnr_readonly(bufnr)
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  if not is_positive_integer(bufnr) or not api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  return bufnr
end

local function resolve_bufnr(bufnr)
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  if not is_positive_integer(bufnr) then
    return nil
  end
  if not api.nvim_buf_is_valid(bufnr) then
    untrack(bufnr)
    return nil
  end
  if tracked[bufnr] and not live_entry(bufnr) then
    untrack(bufnr)
  end
  return bufnr
end

local function is_owned_mode(mode)
  return mode == "owned_display" or mode == "owned_editable"
end

local function get_record(bufnr)
  local entry = live_entry(bufnr)
  return entry and entry.record
end

function M._can_bind(bufnr, reservation)
  local entry = live_entry(bufnr)
  if entry then
    if not entry.record then
      return false, "buffer is being destroyed"
    end
    if entry.prompt_reservation and not rawequal(entry.prompt_reservation, reservation) then
      return false, "buffer is reserved for a prompt"
    end
  end
  return true
end

function M._check_binding(bufnr, reservation)
  assert(M._can_bind(bufnr, reservation))
end

local function clone_record(rec)
  if not rec then
    return nil
  end
  local borrow_tokens = {}
  for tok, active in pairs(rec.borrow_tokens) do
    borrow_tokens[tok] = active
  end
  local decor_ns = {}
  for ns, tokens in pairs(rec.decor_ns) do
    local bucket = {}
    for tok, active in pairs(tokens) do
      bucket[tok] = active
    end
    decor_ns[ns] = bucket
  end
  return {
    owned = rec.owned,
    mode = rec.mode,
    text_writer = rec.text_writer,
    writer_token = rec.writer_token,
    borrow_tokens = borrow_tokens,
    decor_ns = decor_ns,
    role = rec.role,
    client = rec.client,
  }
end

local function has_wipeout_autocmd(bufnr, id)
  local ok, list = pcall(api.nvim_get_autocmds, { event = "BufWipeout", buffer = bufnr })
  if not ok then
    return false
  end
  for _, item in ipairs(list) do
    if item.id == id then
      return true
    end
  end
  return false
end

local function arm_wipeout(bufnr, entry)
  local function schedule_verify(attempt)
    vim.schedule(function()
      if tracked[bufnr] ~= entry then
        return
      end
      if not M._same_buffer(entry.lifetime) then
        untrack(bufnr)
        return
      end
      -- A later BufWipeout handler calling vim.wait() can drain vim.schedule before wipe finishes.
      if has_wipeout_autocmd(bufnr, entry.wipeout) then
        if attempt < 4 then
          local handle = vim.uv.new_idle()
          if handle then
            handle:start(function()
              if not handle:is_closing() then
                pcall(handle.stop, handle)
                pcall(handle.close, handle)
              end
              schedule_verify(attempt + 1)
            end)
          end
        end
        return
      end
      -- Neovim strips buffer-local BufWipeout autocmds even when a wipe is vetoed; re-arm it.
      arm_wipeout(bufnr, entry)
    end)
  end

  entry.wipeout = api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    callback = function()
      schedule_verify(1)
    end,
  })
end

local function track(bufnr, rec)
  assert(not live_entry(bufnr), "buffer is being destroyed")
  untrack(bufnr)
  rec = rec or { owned = false, borrow_tokens = {}, decor_ns = {} }
  local entry = { record = rec, wipeout = 0 }
  -- Defer pruning until wipeout finishes so an aborted BufWipeout retains active grants.
  arm_wipeout(bufnr, entry)
  entry.lifetime = M._pin_buffer(bufnr, entry)
  tracked[bufnr] = entry
  return rec
end

local function read_metadata(opts)
  local role, client = opts.role, opts.client
  assert(role == nil or type(role) == "string", "buffer role must be a string")
  assert(client == nil or type(client) == "string", "buffer client must be a string")
  return role, client
end

local function next_scratch_name(role)
  local name
  repeat
    scratch_id = scratch_id + 1
    name = ("devon://%s#%d"):format(role, scratch_id)
  until vim.fn.bufexists(name) == 0
  return name
end

-- BufNew can expose the display before nvim_create_buf returns its id.
-- Keep readers provisional until the native call confirms the buffer.
local function pending_display(bufnr)
  local scope = allocating
  while scope do
    if not scope.target and bufnr > scope.previous then
      -- Nested events replace <abuf> and can create unrelated buffers.
      -- The allocator's buffer precedes all of them, even after a wipe
      -- has left gaps in the buffer numbers.
      scope.target = bufnr
      for _, id in ipairs(api.nvim_list_bufs()) do
        if id > scope.previous and id < scope.target then
          scope.target = id
        end
      end
    end
    if scope.target == bufnr then
      return scope.readers, scope.mode
    end
    scope = scope.outer
  end
end

---@param opts? DevonScratchOpts
---@return integer
function M.create_scratch(opts)
  opts = opts or {}
  local mode = opts.attachment
  if mode == nil then
    mode = "owned_display"
  end
  assert(is_owned_mode(mode), "scratch attachment must be owned_display or owned_editable")

  local role, client = read_metadata(opts)
  role = role or "scratch"
  local scope = { outer = allocating, previous = vim.fn.bufnr("$"), readers = {}, mode = mode }
  allocating = scope
  local created, bufnr = pcall(api.nvim_create_buf, opts.listed or false, true)
  allocating = scope.outer
  if not created then
    error(bufnr, 0)
  end
  local created_track = false
  local mutated_owned = false

  local ok, err = pcall(function()
    local rec = get_record(bufnr)
    -- BufNew or BufAdd may already have registered decorations on the scratch buffer.
    assert(not rec or rec.mode == nil, "new scratch buffer already has an attachment")
    if not rec then
      rec = track(bufnr)
      created_track = true
    end
    rec.owned = true
    rec.mode = mode
    rec.role = role
    rec.client = client
    mutated_owned = true
    if opts._prompt_reservation then
      -- OptionSet, BufFilePost and FileType can expose the buffer to other clients.
      assert(
        mode == "owned_editable" and type(opts._prompt_reservation) == "table",
        "invalid prompt reservation"
      )
      tracked[bufnr].prompt_reservation = opts._prompt_reservation
    end
    -- Managed displays and editable drafts can be shared as early as
    -- BufFilePost. A caller-created scratch still belongs to its caller.
    if opts._owner then
      local holders = scope.target == bufnr and scope.readers or {}
      holders[opts._owner] = true
      tracked[bufnr].holders = holders
    end

    local bo = vim.bo[bufnr]
    bo.buftype = "nofile"
    bo.bufhidden = "hide"
    bo.swapfile = false
    bo.modifiable = mode == "owned_editable" and opts.modifiable == true
    vim.b[bufnr].devon_role = role
    vim.b[bufnr].devon_client = client or ""
    api.nvim_buf_set_name(bufnr, next_scratch_name(role))
    if opts.filetype ~= nil then
      bo.filetype = opts.filetype
    end
    assert(api.nvim_buf_is_valid(bufnr), "scratch buffer was wiped during setup")
  end)
  if not ok then
    local entry = tracked[bufnr]
    if entry and entry.holders and entry.holders[opts._owner] then
      entry.holders[opts._owner] = nil
      if next(entry.holders) then
        -- Only this constructor failed. A successor still owns the display.
        error(err, 0)
      end
      entry.holders = nil
    end
    pcall(api.nvim_buf_delete, bufnr, { force = true })
    if not api.nvim_buf_is_valid(bufnr) then
      untrack(bufnr)
    elseif mutated_owned then
      local rec = get_record(bufnr)
      if rec then
        rec.owned = false
        rec.mode = nil
        rec.role = nil
        rec.client = nil
        tracked[bufnr].prompt_reservation = nil
        if
          created_track
          and not rec.writer_token
          and next(rec.borrow_tokens) == nil
          and next(rec.decor_ns) == nil
        then
          untrack(bufnr)
        end
      end
    end
    error(err, 0)
  end
  return bufnr
end

-- Scratch buffers created by widgets, windows and layouts can outlive their first
-- client. A writer grant alone never transfers ownership of a lent buffer.
function M._hold_display(bufnr, widget)
  M._check_binding(bufnr, widget._prompt_reservation)
  local entry = live_entry(bufnr)
  local holders = entry and entry.holders
  if not holders then
    local mode
    holders, mode = pending_display(bufnr)
    -- BufNew exposes the id before a window can infer its editable binding.
    assert(mode ~= "owned_editable", "cannot bind an editor during scratch allocation")
  end
  if holders then
    holders[widget] = true
    return bufnr
  end
end

function M._release_owned(bufnr, owner)
  local entry = live_entry(bufnr)
  if entry and entry.holders then
    M._release_display(bufnr, owner)
  else
    M.destroy(bufnr)
  end
end

function M._release_display(bufnr, widget)
  local entry = live_entry(bufnr)
  if not (entry and entry.holders) then
    local pending = pending_display(bufnr)
    if pending then
      pending[widget] = nil
    end
    return
  end
  local holders = entry.holders
  if not holders[widget] then
    return
  end
  holders[widget] = nil
  if not next(holders) and entry.record then
    -- A low-level writer might not manage its own scratch lifetime. Keep
    -- the last claim retryable until both the writer and any veto are gone.
    holders[widget] = true
    assert(not entry.record.writer_token, "cannot release a display with an active writer")
    M.destroy(bufnr)
  end
end

-- Pin the incoming display before a native swap can run client cleanup.
-- Keep the outgoing display until the actual binding is known.
function M._reserve_display(owner, current)
  local held = owner.display_holds
  if
    current
    and current ~= owner.owned_bufnr
    and not (held and held[current])
    and M._hold_display(current, owner)
  then
    held = held or {}
    owner.display_holds = held
    held[current] = true
    return true
  end
end

-- A pane may still be detaching the previous writer. Keep failed releases
-- for destroy().
function M._sync_displays(owner, current, retiring)
  M._reserve_display(owner, current)
  local held = owner.display_holds
  if held then
    local generation = (owner.display_generation or 0) + 1
    owner.display_generation = generation
    for b in pairs(held) do
      if b ~= current and b ~= retiring then
        M._release_display(b, owner)
        held[b] = nil
        -- BufWipeout can synchronously commit a different binding. Its
        -- release pass already accounted for the surviving holders.
        if generation ~= owner.display_generation then
          return
        end
      end
    end
    if not next(held) then
      owner.display_holds = nil
    end
  end
end

-- Protected calls and explicit context switches can invoke widget helpers.
-- Other native frames can be delivering an independent editor callback.
local attach_bridges = {
  [pcall] = true,
  [xpcall] = true,
  [api.nvim_buf_call] = true,
  [api.nvim_win_call] = true,
}

local function in_widget_attach()
  local level = 2
  while true do
    local frame = debug.getinfo(level, "Sf")
    if not frame or (frame.what == "C" and not attach_bridges[frame.func]) then
      return false
    end
    if rawequal(frame.func, M._attach_widget) then
      return true
    end
    level = level + 1
  end
end

-- Capture a fresh grant at issuance, before a later callback can replace it.
function M._attach_widget(widget, ctx, capture_writer)
  local outer = attaching
  local scope = capture_writer and { widget = widget, bufnr = ctx.bufnr }
  attaching = scope
  local ok, err = pcall(widget.attach, widget, ctx)
  attaching = outer
  return ok, err, scope and scope.writer_token
end

---@param bufnr integer
---@param mode DevonAttachmentMode
---@param opts? { ns?: integer, role?: string, client?: string }
---@return table token
function M.attach(bufnr, mode, opts)
  bufnr = assert(resolve_bufnr(bufnr), "invalid buffer number")
  M._check_binding(bufnr)
  assert(not pending_display(bufnr), "cannot acquire a buffer during scratch allocation")
  opts = opts or {}
  local rec = get_record(bufnr)

  if is_owned_mode(mode) then
    assert(rec and rec.owned and rec.mode == mode, "matching owned scratch buffer required")
  else
    assert(mode == "lent_display" or mode == "borrowed_readonly", "invalid buffer attachment mode")
    assert(not rec or not rec.owned, "caller attachment requires a non-owned buffer")
    assert(not rec or rec.mode == nil or rec.mode == mode, "conflicting buffer attachment mode")
  end
  assert(not rec or not rec.writer_token, "buffer already has a text writer")

  local ns = opts.ns
  if mode ~= "borrowed_readonly" then
    assert(is_positive_integer(ns), "text writer namespace must be a positive integer")
    assert(not rec or next(rec.borrow_tokens) == nil, "buffer already has read-only borrowers")
  end

  local role, client = read_metadata(opts)
  rec = rec or track(bufnr)
  local token = {}
  rec.mode = mode
  if mode == "borrowed_readonly" then
    rec.borrow_tokens[token] = true
  else
    rec.text_writer = ns
    rec.writer_token = token
    if
      attaching
      and attaching.bufnr == bufnr
      and not attaching.writer_token
      and (rawequal(opts._widget, attaching.widget) or (opts._widget == nil and in_widget_attach()))
    then
      attaching.writer_token = token
    end
  end
  if mode == "lent_display" or role ~= nil then
    rec.role = role
  end
  if mode == "lent_display" or client ~= nil then
    rec.client = client
  end
  return token
end

---@param bufnr integer
---@param ns integer
---@return table token
function M.attach_decor(bufnr, ns)
  bufnr = assert(resolve_bufnr(bufnr), "invalid buffer number")
  assert(is_positive_integer(ns), "decoration namespace must be a positive integer")

  local rec = get_record(bufnr) or track(bufnr)
  local tokens = rec.decor_ns[ns] or {}
  local token = {}
  tokens[token] = true
  rec.decor_ns[ns] = tokens
  return token
end

-- A window can show an existing writer's buffer as code without taking over its grant.
---@param bufnr integer
---@param opts? { role?: string, client?: string }
---@return table?
function M._attach_borrow(bufnr, opts)
  M._check_binding(bufnr)
  local rec = get_record(bufnr)
  if rec and rec.owned then
    return nil
  end
  if rec and rec.mode == "lent_display" then
    borrow_guard_ns = borrow_guard_ns or api.nvim_create_namespace("")
    return M.attach_decor(bufnr, borrow_guard_ns)
  end
  return M.attach(bufnr, "borrowed_readonly", opts)
end

---@param winid integer
---@param is_expected_buffer? fun(bufnr: integer): boolean
function M._track_window(winid, is_expected_buffer)
  window_bindings[winid] = is_expected_buffer
end

-- Text excludes the number, fold and sign columns. Chrome still spans the
-- entire window, even when the host changes these gutters without a resize.
function M._text_width(winid)
  local info = vim.fn.getwininfo(winid)[1]
  local width = api.nvim_win_get_width(winid)
  return math.max(0, width - (info and info.textoff or 0)), width
end

function M._watch_raw_window(raw, on_lost, on_visibility)
  local winid, bufnr = raw.winid, raw.bufnr
  local active, pending = true, false
  local function lost()
    return not api.nvim_win_is_valid(winid)
      or api.nvim_win_get_buf(winid) ~= bufnr
      or not raw.lifetime
      or not M._same_buffer(raw.lifetime)
  end

  local id = api.nvim_create_autocmd({ "BufEnter", "BufWinEnter", "User", "SafeState" }, {
    callback = function(event)
      -- A non-nested host callback can close or redirect the window without
      -- emitting its usual events. A User handler can run later in this event.
      if event.event ~= "User" and not lost() then
        -- Changing a background float's hide flag may only reach SafeState.
        if event.event == "SafeState" and on_visibility then
          on_visibility(not api.nvim_win_get_config(winid).hide)
        end
        return
      end
      if pending then
        return
      end
      pending = true
      vim.schedule(function()
        pending = false
        if active and lost() then
          on_lost()
        end
      end)
    end,
  })
  return function()
    active = false
    api.nvim_del_autocmd(id)
  end
end

-- Non-nested autocmds can switch buffers without firing a second enter event.
---@param bufnr integer
---@return boolean
function M._pending_borrow(bufnr)
  for winid, is_expected_buffer in pairs(window_bindings) do
    if
      not is_expected_buffer(bufnr)
      and api.nvim_win_is_valid(winid)
      and api.nvim_win_get_buf(winid) == bufnr
    then
      return true
    end
  end
  return false
end

---@param bufnr integer
---@return BufferOwnership?
function M.record(bufnr)
  return clone_record(get_record(resolve_bufnr_readonly(bufnr)))
end

local function release_decor(rec, token)
  for ns, tokens in pairs(rec.decor_ns) do
    if tokens[token] then
      tokens[token] = nil
      if next(tokens) == nil then
        rec.decor_ns[ns] = nil
      end
      return true
    end
  end
  return false
end

---@param bufnr integer
---@param token table
function M.detach(bufnr, token)
  bufnr = resolve_bufnr(bufnr)
  local rec = get_record(bufnr)
  if not rec or type(token) ~= "table" then
    return
  end

  if rawequal(rec.writer_token, token) then
    rec.writer_token = nil
    rec.text_writer = nil
  elseif rec.borrow_tokens[token] then
    rec.borrow_tokens[token] = nil
  elseif not release_decor(rec, token) then
    return
  end

  if rec.owned or rec.writer_token or next(rec.borrow_tokens) then
    return
  end
  if next(rec.decor_ns) then
    rec.mode = nil
    rec.role = nil
    rec.client = nil
  else
    untrack(bufnr)
  end
end

---@param bufnr integer
function M.destroy(bufnr)
  bufnr = resolve_bufnr(bufnr)
  local entry = live_entry(bufnr)
  if not entry or not entry.record or not entry.record.owned then
    return
  end
  local rec = entry.record
  local editable = rec.mode == "owned_editable"
  local prev_modifiable = editable and vim.bo[bufnr].modifiable

  -- Hide record before mutating options or deleting so OptionSet/teardown handlers cannot re-enter.
  entry.record = nil
  local ok, err = pcall(function()
    if editable then
      vim.bo[bufnr].modifiable = false
    end
    if M._same_buffer(entry.lifetime) then
      api.nvim_buf_delete(bufnr, { force = true })
    end
    if M._same_buffer(entry.lifetime) then
      error("failed to delete owned buffer", 0)
    end
  end)
  if not ok and editable and M._same_buffer(entry.lifetime) then
    -- Keep new bindings blocked while the rollback can run OptionSet.
    pcall(function()
      vim.bo[bufnr].modifiable = prev_modifiable
    end)
  end
  if M._same_buffer(entry.lifetime) then
    entry.record = rec
  elseif tracked[bufnr] == entry then
    untrack(bufnr)
  end
  if not ok then
    error(err, 0)
  end
end

---@param bufnr integer
---@param locked boolean
function M.set_editable_locked(bufnr, locked)
  bufnr = resolve_bufnr(bufnr)
  local rec = get_record(bufnr)
  if rec and rec.owned and rec.mode == "owned_editable" then
    vim.bo[bufnr].modifiable = not locked
  end
end

local function sync_undo(bufnr)
  if api.nvim_buf_is_loaded(bufnr) then
    api.nvim_buf_call(bufnr, function()
      vim.cmd("noautocmd let &l:undolevels = &l:undolevels")
    end)
  end
end

---Group a lent display update separately from the caller's undo blocks.
---@param bufnr integer
---@param fn function
function M.with_undo_preserved(bufnr, fn)
  bufnr = assert(resolve_bufnr(bufnr), "invalid buffer number")
  local rec = get_record(bufnr)
  if not rec or rec.mode ~= "lent_display" then
    return fn()
  end

  local function finish(ok, ...)
    sync_undo(bufnr)
    if not ok then
      error((...), 0)
    end
    return ...
  end

  -- Assigning the local option to itself closes the undo block without clearing history.
  sync_undo(bufnr)
  return finish(pcall(fn))
end

---Write raw text to a register, defaulting to the unnamed register.
---@param text string
---@param opts? { register?: string, regtype?: string }
function M.yank(text, opts)
  assert(type(text) == "string", "yank text must be a string")
  assert(opts == nil or type(opts) == "table", "yank options must be a table")

  opts = opts or {}
  local register = opts.register
  local regtype = "c"
  if register == nil then
    register = '"'
  else
    assert(
      type(register) == "string" and #register == 1 and register:match('^[a-zA-Z0-9"@*+_/=#%-]$'),
      "yank register must be a single writable register name"
    )
    regtype = opts.regtype or "c"
  end

  local contents = text
  if text:find("%z") then
    -- Neovim represents embedded NULs as newlines within register-list entries.
    local lines = vim.split(text, "\n", { plain = true, trimempty = false })
    for index, line in ipairs(lines) do
      lines[index] = line:gsub("%z", "\n")
    end
    contents = lines
  end

  -- setreg() bypasses 'clipboard' redirection for unnamed writes.
  assert(vim.fn.setreg(register, contents, regtype) == 0, "failed to write yank register")
end

-- Neovim records the departing cursor in the '" mark when the last
-- window leaves a file. A preview must not become its last edit.
function M._save_borrowed_mark(bufnr)
  local rec = get_record(bufnr)
  if not rec or rec.mode ~= "borrowed_readonly" then
    return
  end
  local readers = vim.fn.win_findbuf(bufnr)
  if #readers ~= 1 then
    return
  end
  local mark = api.nvim_buf_get_mark(bufnr, '"')
  local cursor = api.nvim_win_get_cursor(readers[1])
  if vim.deep_equal(mark, cursor) then
    return
  end
  local tick = api.nvim_buf_get_changedtick(bufnr)
  return function()
    -- Leave a host edit or a newer explicit mark alone.
    if
      api.nvim_buf_is_loaded(bufnr)
      and tick == api.nvim_buf_get_changedtick(bufnr)
      and vim.deep_equal(api.nvim_buf_get_mark(bufnr, '"'), cursor)
    then
      if mark[1] == 0 then
        api.nvim_buf_del_mark(bufnr, '"')
      else
        api.nvim_buf_set_mark(bufnr, '"', mark[1], mark[2], {})
      end
    end
  end
end

-- Keep displaced buffers loaded across native window operations, including
-- when a default local policy inherits 'nohidden'. Return pcall's status.
function M._retain_buffer(bufnr, action, ...)
  local hidden = vim.bo[bufnr].bufhidden
  local retain = hidden ~= "hide" and (hidden ~= "" or not vim.o.hidden)
  if retain then
    vim.bo[bufnr].bufhidden = "hide"
  end
  local restore = M._save_borrowed_mark(bufnr)
  local ok, result = pcall(action, ...)
  if retain and api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].bufhidden == "hide" then
    vim.bo[bufnr].bufhidden = hidden
  end
  if restore then
    restore()
  end
  return ok, result
end

local mounted = setmetatable({}, { __mode = "v" })

local function unlink(raw)
  if raw.lifetime then
    M._unpin_buffer(raw.lifetime, raw)
    raw.lifetime = nil
  end
  local prior, successor = raw.prior, raw.successor
  if prior then
    prior.successor = successor
  end
  if successor then
    successor.previous, successor.view = raw.previous, raw.view
    successor.prior = prior
  elseif mounted[raw.winid] == raw then
    mounted[raw.winid] = prior
  end
  raw.prior, raw.successor, raw.blocked = nil, nil, nil
end

-- Each native window owns one stack of live raw bindings. Link before
-- swapping: BufWinEnter can dispose the displaced binding synchronously.
function M._link_restore(raw)
  local prior = mounted[raw.winid]
  if prior and not M._same_buffer(prior.lifetime) then
    prior = nil
  end
  -- BufWinLeave still shows the outgoing display. The outer native swap
  -- would overwrite a mount accepted here, unlike one in BufWinEnter.
  if prior and prior.bufnr ~= prior.previous then
    assert(
      not (
          prior.restoring and raw.previous == prior.bufnr
          or prior.mounting and raw.previous == prior.previous
        ),
      "raw window is changing buffers"
    )
  end
  -- During a hand-back, BufWinEnter may already see the predecessor.
  if prior and prior.prior and raw.previous ~= prior.bufnr and raw.previous == prior.previous then
    unlink(prior)
    prior = mounted[raw.winid]
  end
  if prior and raw.previous == prior.bufnr then
    raw.prior, prior.successor = prior, raw
  end
  raw.lifetime = M._pin_buffer(raw.bufnr, raw)
  mounted[raw.winid] = raw
end

function M._inherit_restore(raw)
  -- A blocked predecessor no longer has a writer. Only a successful
  -- replacement takes over its retry, not a failed mount.
  if raw.prior and raw.prior.blocked then
    unlink(raw.prior)
  end
end

local function can_restore(raw)
  -- Restoration belongs to the latest raw binding of this window. A writer
  -- elsewhere can keep the same display live while this host gets it back.
  if mounted[raw.winid] == raw then
    return true
  end
  -- BufWinEnter can retire the predecessor after the native swap has
  -- returned it to the window, before its successor has left the stack.
  local successor = raw.successor
  return successor and successor.restoring and successor.previous == raw.bufnr
end

function M._restore_display(owner, raw, restore)
  while restore and raw.lifetime and M._same_buffer(raw.lifetime) and can_restore(raw) do
    local previous = raw.previous
    raw.restoring = true
    local ok, err = pcall(owner._restore_raw, owner, raw)
    raw.restoring = nil
    if not ok then
      owner.pending_restores = owner.pending_restores or {}
      owner.pending_restores[raw.winid] = raw
      raw.blocked = true
      error(err, 0)
    end
    if previous == raw.previous or raw.successor then
      break
    end
    -- BufWinLeave can retire the destination while swapping. A lent
    -- display can survive and become current even after its owner left.
    if api.nvim_win_is_valid(raw.winid) and api.nvim_win_get_buf(raw.winid) == previous then
      raw.bufnr = previous
    end
  end
  unlink(raw)
end

function M._retry_restores(owner)
  local pending = owner.pending_restores
  if not pending then
    return
  end
  owner.pending_restores = nil
  local failure
  for _, raw in pairs(pending) do
    if raw.blocked then
      local ok, err = pcall(M._restore_display, owner, raw, true)
      if not ok and not failure then
        failure = { err }
      end
    end
  end
  if failure then
    error(failure[1], 0)
  end
end

function M._swap_display_buffer(winid, previous, target)
  local ok, err = M._retain_buffer(previous, function()
    if api.nvim_win_is_valid(winid) and api.nvim_win_get_buf(winid) == previous then
      api.nvim_win_set_buf(winid, target)
    end
  end)
  if not ok then
    error(err, 0)
  end
end

return M
