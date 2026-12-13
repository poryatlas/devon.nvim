local buf = require("devon.buf")
local render = require("devon.render")
local style = require("devon.style")
local text = require("devon.text")
local theme = require("devon.theme")
local win = require("devon.win")

local api = vim.api
local M = {}

---@class DevonActionBindingSpec: DevonActionSpec
---@field fn? fun(ctx: DevonActionCtx)
---@field run? fun(ctx: DevonActionCtx)
---@field hidden? boolean

---@class DevonActionHelpOpts: DevonStyle
---@field setup_opts? table
---@field client? string
---@field owner_win? integer
---@field owner_zindex? integer
---@field avail_width? integer
---@field avail_height? integer

---@class DevonActionAttachOpts: DevonActionHelpOpts
---@field winid? integer
---@field source? DevonSelectionSource
---@field pane? string
---@field widget? DevonWidget
---@field layout? DevonLayout
---@field help_key? string | false
---@field role? string

---@class DevonActionEntry
---@field winid integer
---@field sequence integer
---@field active? fun(): boolean
---@field source? DevonSelectionSource
---@field pane? string
---@field widget? DevonWidget
---@field layout? DevonLayout
---@field specs DevonActionBindingSpec[]
---@field detach fun()
---@field spec_by_slot table<ActionSlot, DevonActionBindingSpec>

---@class ActionOwnership
---@field key string
---@field saved? table
---@field alternate? { key: string, saved?: table, primary?: table }
---@field replaced? boolean

---@class ActionSlot
---@field key string
---@field lhs string
---@field nowait boolean
---@field ownership ActionOwnership
---@field saved_primary? table
---@field before_split? table<string, boolean>
---@field original_mask? integer Native modes before the first dispatcher split this key.
---@field order? table Shared only until the first dispatcher is restored.
---@field input_order? table Native prefix positions retained while input changes dispatcher order.
---@field remap? integer Modes the host replaced together during this activation.
---@field alias? { key: string, saved?: table, primary?: table }
---@field mode string
---@field bufnr integer
---@field desc? string
---@field dispatcher? fun(): string
---@field gate? boolean
---@field generation? integer
---@field pending? { winid: integer, entry: DevonActionEntry, alias?: string }
---@field subscribers table<integer, DevonActionEntry>

---@type table<integer, table<string, table<string, ActionSlot>>>
local slots = {}
local wipeouts = {}
local focus_watcher, key_watcher
local synced_win, synced_buf
local dispatchers, next_generation = {}, 0
local next_entry = 0
local input_key, replaying_key

-- Expand combined native modes so overlapping bindings share the same slots.
local combined_modes = { [""] = { "n", "x", "s", "o" }, v = { "x", "s" }, ["!"] = { "i", "c" } }
local mode_order = { "n", "i", "x", "s", "o", "c", "l", "t" }
local mode_bits = { n = 1, x = 2, o = 4, c = 8, i = 16, l = 32, s = 64, t = 128 }

local function positive_integer(value)
  return type(value) == "number" and value > 0 and value % 1 == 0
end

local function literal_notation(key)
  return (key:gsub("[<\\\22]", { ["<"] = "<lt>", ["\\"] = "<Bslash>", ["\22"] = "<Char-22>" }))
end

local function expand_local_leader(key)
  if not key:lower():find("<localleader>", 1, true) then
    return key
  end
  -- Neovim supplies the literal leader bytes, including the default backslash.
  local leader = literal_notation(api.nvim_replace_termcodes("<LocalLeader>", true, true, true))
  -- A raw CTRL-V, or a backslash without 'cpoptions' B, quotes the following byte.
  local escapes = vim.o.cpoptions:find("B", 1, true) and "\22" or "\\\22"
  local pattern = "([" .. escapes .. "]*)(<%a+>)"
  local expanded = key:gsub(pattern, function(prefix, token)
    if #prefix % 2 == 0 and token:lower() == "<localleader>" then
      return prefix .. leader
    end
  end)
  return expanded
end

local function normalize_lhs(key)
  assert(type(key) == "string" and key ~= "" and not key:find("%z"), "invalid action key")
  local lower = key:lower()
  assert(not lower:find("<leader>", 1, true), "action keys cannot use <leader>")
  assert(not lower:find("<sid>", 1, true), "action keys cannot use a script-local <SID>")
  key = expand_local_leader(key)
  local lhs = api.nvim_replace_termcodes(key, true, true, true)
  assert(lhs ~= "" and #lhs <= 50, "invalid action key length")
  return lhs, key
end

local function key_notation(lhs)
  return (vim.fn.keytrans(lhs):gsub("\\", "<Bslash>"))
end

local function resolve_help_key(bufnr, opts)
  if opts.help_key ~= nil then
    return opts.help_key
  end
  local record = buf.record(bufnr)
  if opts.role == "code" or (record and record.mode == "borrowed_readonly") then
    return false
  end
  local default = opts.setup_opts and opts.setup_opts.help_key
  if default ~= nil then
    return default
  end
  return "g?"
end

local function normalize_bindings(specs, help_key, show_help, explicit_help)
  local bindings, seen = {}, {}
  local function add(spec, mode, lhs, key)
    assert(
      lhs:sub(1, 1) ~= "?" or (mode ~= "n" and mode ~= "x" and mode ~= "o"),
      "? is reserved for reverse search"
    )
    seen[mode] = seen[mode] or {}
    assert(not seen[mode][lhs], ("duplicate action for mode %q and key %q"):format(mode, spec.key))
    seen[mode][lhs] = true
    bindings[#bindings + 1] =
      { mode = mode, lhs = lhs, key = key, spec = spec, nowait = spec.nowait == true }
  end

  for _, spec in ipairs(specs) do
    assert(type(spec) == "table", "action spec must be a table")
    assert(spec.desc == nil or type(spec.desc) == "string", "action description must be a string")
    local run = spec.run or spec.fn
    assert(run == nil or type(run) == "function", "action callback must be a function")
    local lhs, key = normalize_lhs(spec.key)
    local modes = spec.mode
    if modes == nil or type(modes) == "string" then
      modes = { modes or "n" }
    end
    assert(vim.islist(modes) and #modes > 0, "action mode must be a string or a list of modes")
    for _, mode in ipairs(modes) do
      assert(mode_bits[mode] or combined_modes[mode], "invalid action mode")
      for _, native_mode in ipairs(combined_modes[mode] or { mode }) do
        add(spec, native_mode, lhs, key)
      end
    end
  end

  if help_key ~= false and help_key ~= "" then
    local lhs, key = normalize_lhs(help_key)
    if explicit_help or not (seen.n and seen.n[lhs]) then
      add({ key = help_key, desc = "Show action help", run = show_help }, "n", lhs, key)
    end
  end
  return bindings
end

local function subscriber(slot, winid)
  local entry = slot.subscribers[winid]
  if entry and (not entry.active or entry.active()) then
    return entry
  end
  return slot.subscribers[0]
end

local function local_mapping(key, mode)
  local mapping = vim.fn.maparg(key, mode, false, true)
  return mapping.buffer == 1 and mapping or nil
end

local function snapshot_mapping(key, mode)
  local saved = local_mapping(key, mode)
  if not saved or saved.lhsrawalt or not saved.lhsraw:find("[%c\128]") then
    return saved
  end

  -- maparg(<NL>) can return the simplified half of a native <C-j> mapping.
  -- Keep both dictionaries so detach can also restore either half independently.
  local primary
  for _, map in ipairs(vim.fn.maplist()) do
    if map.buffer == 1 and bit.band(map.mode_bits, mode_bits[mode]) ~= 0 then
      if map.lhsraw == saved.lhsraw then
        return saved
      end
      if map.lhsrawalt == saved.lhsraw then
        primary = map
      end
    end
  end
  return saved, primary
end

-- Restoring one mode of a :map, :vmap or :map! splits the native entry.
-- Compare the binding visible in the requested mode, not its former siblings.
local function same_mapping(current, saved)
  if current and saved then
    current.mode, current.mode_bits = saved.mode, saved.mode_bits
  end
  return vim.deep_equal(current, saved)
end

local function restore_key(bufnr, mode, key, saved, paired)
  if not saved then
    pcall(api.nvim_buf_del_keymap, bufnr, mode, key)
    return
  end
  -- mapset uses the textual lhs to remove the current mapping.
  local restored = vim.tbl_extend("force", saved, { lhs = key })
  if not paired then
    restored.lhsrawalt = nil
  end
  vim.fn.mapset(mode, false, restored)
end

-- Two actions can displace overlapping native mappings. A split of a
-- combined mode moves one key to the front, so the order visible to the
-- second action is no longer the order the host established.
local function prefix_peers(slot, visit)
  local saved = slot.ownership.saved
  if not saved then
    return
  end
  for _, peer in pairs((slots[slot.bufnr] or {})[slot.mode] or {}) do
    local other = peer.ownership.saved
    if peer ~= slot and peer.generation and other then
      local length = math.min(#saved.lhsraw, #other.lhsraw)
      if saved.lhsraw:sub(1, length) == other.lhsraw:sub(1, length) then
        visit(peer, other)
      end
    end
  end
end

-- mapset prepends the restored key. If that would reverse a <nowait>
-- decision, put just the higher-priority part of that prefix back in
-- order. Read the live definitions here, including keys added by the host
-- while the guard was active. Never replay a saved peer or a sibling mode.
local function input_priority(bufnr, mode, slot)
  local saved = slot.ownership.saved
  if not saved then
    return
  end
  local key, prior = saved.lhsraw, slot.before_split
  local higher, before, prefix = {}, true, nil
  for _, map in ipairs(api.nvim_buf_get_keymap(bufnr, mode)) do
    local lhs = map.lhsraw
    if lhs == key then
      before = false
    elseif
      map.callback ~= slot.dispatcher
      and ((before and prior[lhs] ~= false) or prior[lhs])
      and lhs:sub(1, 1) == key:sub(1, 1)
    then
      local peer = ((slots[bufnr] or {})[mode] or {})[lhs]
      local displaced = peer
        and peer.generation
        and map.callback == peer.dispatcher
        and peer.ownership.saved
      local immediate = map.nowait == 1 or (displaced and displaced.nowait == 1)
      if immediate and key:sub(1, #lhs) == lhs and (not prefix or #lhs < #prefix) then
        prefix = lhs
      elseif not prefix and saved.nowait == 1 and lhs:sub(1, #key) == key then
        prefix = key
      end
      higher[#higher + 1] = map
    end
  end
  if prefix then
    local restore = {}
    for i = #higher, 1, -1 do
      local map = higher[i]
      if map.lhsraw:sub(1, #prefix) == prefix then
        -- Use the live dictionary, including only aliases still paired
        -- by Neovim. A separately rebound control key has its own entry.
        restore[#restore + 1] = map
      end
    end
    return restore
  end
end

-- Restoring a sibling can split a combined host rebind. Record its scope
-- on every displaced dispatcher before the first mode is restored.
local function note_replacement(slot, current)
  if current and current.mode_bits ~= mode_bits[slot.mode] then
    for mode, group in pairs(slots[slot.bufnr] or {}) do
      local peer = group[slot.lhs]
      if
        peer
        and peer ~= slot
        and peer.generation
        and bit.band(current.mode_bits, mode_bits[mode]) ~= 0
      then
        peer.remap = current.mode_bits
        slot.remap = current.mode_bits
      end
    end
  end
  return slot.remap or (current and current.mode_bits)
end

-- A key can already have distinct native positions in multiple modes.
-- Interleave equally ranked dispatchers, then put new modes after native
-- ones. The surviving siblings distinguish an expansion in place from a
-- deletion followed by a wider rebind, even for the oldest original key.
local function arrange_separate_modes(active, keys, maps, head, family, count)
  local n, immediate = 0, false
  for _, s in pairs(active) do
    if s.original_mask and s.original_mask ~= mode_bits[s.mode] then
      return
    end
    immediate = immediate or s.nowait
    if s.original_mask then
      n = n + 1
    end
  end
  if n <= count then
    return
  end
  -- Interleave immediate insert/command keys only while neither mode is
  -- reading. prepare_input restores their active priority before input.
  local _, first = next(active)
  local prior = first.input_order
  if immediate and (family ~= "!" or vim.fn.mode(1) ~= "n") then
    return
  end
  local group =
    { family = family, active = active, keys = keys, rank = {}, hosts = {}, count = count }
  group.immediate = immediate
  local live, sequence = {}, {}
  for i, map in ipairs(maps) do
    local s = active[map.callback]
    if s then
      live[s] = map
      if s.original_mask then
        group.rank[s] = i
      end
    elseif map.lhsraw:sub(1, 1) == head then
      if map.lhsrawalt or map.lhsraw:find("[%c\128]") or map.mode_bits ~= mode_bits[map.mode] then
        return
      end
      -- Preserve only the position of a host prefix displaced by this group.
      for key in pairs(keys) do
        if key:sub(1, #map.lhsraw) ~= map.lhsraw then
          return
        end
      end
      if map.nowait == 1 then
        local earlier = false
        for prior in pairs(live) do
          if prior.mode == map.mode then
            earlier = true
            break
          end
        end
        if not earlier then
          return
        end
      end
      group.hosts[map.mode] = group.hosts[map.mode] or {}
      group.hosts[map.mode][map.lhsraw] = i
    end
  end
  -- Temporary input guards split and promote mappings. Reuse the positions
  -- from before input only if every live slot belongs to that same group.
  for _, s in pairs(active) do
    if not live[s] then
      return
    end
    if s.input_order ~= prior then
      prior = nil
    end
  end
  if prior then
    group.hosts, group.rank = prior.hosts, prior.rank
    for _, s in pairs(active) do
      s.input_order = nil
    end
  end
  -- Keep a fixed order of keys inside each interleaved row.
  for lhs, peers in vim.spairs(keys) do
    peers.before = #sequence
    sequence[#sequence + 1] = lhs
    table.sort(peers, function(a, b)
      return (group.rank[a] or math.huge) < (group.rank[b] or math.huge)
    end)
  end
  for row = #keys[sequence[1]], 1, -1 do
    for i = #sequence, 1, -1 do
      local s = keys[sequence[i]][row]
      s.order = group
      vim.fn.mapset(s.mode, false, live[s])
    end
  end
  return true
end

-- A combined rebind reuses the first matching entry in Neovim's list.
-- Put the dispatchers standing in for native entries first, followed by
-- their extra modes in the same order. If the host deletes a single-mode
-- key first, the replacement lands among those extra modes instead.
-- A plain special key (e.g. <Tab>) is one entry. Don't split a native
-- alias pair or reapply a dispatcher over a separately rebound alias.
local function arrange_dispatchers(slot)
  local mode = slot.mode
  if slot.gate or mode == "l" or mode == "t" then
    return
  end
  local groups = slots[slot.bufnr]
  local family = (mode == "i" or mode == "c") and "!" or ""
  if
    (mode == "x" or mode == "s")
    and not (groups.n and groups.n[slot.lhs])
    and not (groups.o and groups.o[slot.lhs])
  then
    family = "v"
  end
  local modes = combined_modes[family]
  local head = slot.lhs:sub(1, 1)
  local active, keys, singles = {}, {}, {}
  local count = 0
  for _, m in ipairs(modes) do
    if not groups[m] or not groups[m][slot.lhs] or not groups[m][slot.lhs].generation then
      return
    end
    for lhs, s in pairs(groups[m]) do
      if lhs:sub(1, 1) == head and s.generation then
        if s.alias or s.saved_primary or s.gate then
          return
        end
        active[s.dispatcher] = s
        if not keys[lhs] then
          keys[lhs] = { masks = {} }
        end
        table.insert(keys[lhs], s)
        if s.original_mask and not keys[lhs].displaced then
          keys[lhs].displaced = true
          count = count + 1
        end
        if s.original_mask == mode_bits[m] then
          singles[m] = (singles[m] or 0) + 1
        end
      end
    end
  end
  if count < 2 or not next(singles) or not keys[slot.lhs].displaced then
    return
  end
  -- A newly introduced action has no native position to reconstruct.
  -- It can't serve as a marker for a host key that was deleted first.
  for lhs, key in pairs(keys) do
    if not key.displaced then
      keys[lhs] = nil
      for _, s in ipairs(key) do
        active[s.dispatcher] = nil
      end
    elseif #key ~= #modes then
      return
    end
  end
  local maps = api.nvim_buf_get_keymap(slot.bufnr, family)
  if arrange_separate_modes(active, keys, maps, head, family, count) then
    return
  end
  local native, live, primary = {}, {}, {}
  for i = #maps, 1, -1 do
    local map = maps[i]
    local s = active[map.callback]
    if not s and map.nowait == 1 and map.lhsraw:sub(1, 1) == head then
      -- Never move a dispatcher ahead of a host's immediate prefix.
      for lower in pairs(live) do
        if
          bit.band(map.mode_bits, mode_bits[lower.mode]) ~= 0
          and lower.lhs:sub(1, #map.lhsraw) == map.lhsraw
        then
          return
        end
      end
    end
    if s then
      live[s] = map
      local key = keys[s.lhs]
      local mask = s.original_mask
      if mask and not key.masks[mask] then
        key.masks[mask] = true
        for _, peer in ipairs(key) do
          if peer.original_mask == mask and (singles[peer.mode] or 0) > (singles[s.mode] or 0) then
            s = peer
          end
        end
        primary[s] = true
        native[#native + 1] = s
      end
    end
  end
  -- Splitting a combined key may have changed its physical position. Use
  -- the pre-split order if all keys have the same original mode in common.
  if #native == count then
    for _, s in ipairs(native) do
      if s.mode ~= native[1].mode then
        return
      end
    end
    for i = 2, #native do
      local s, j = native[i], i
      while j > 1 and s.before_split[native[j - 1].lhs] do
        native[j] = native[j - 1]
        j = j - 1
      end
      native[j] = s
    end
  end
  -- A host prefix in another mode can be ahead of a single-mode
  -- entry. Keep only its position and scope, never a stale callback.
  local ahead = {}
  for _, s in ipairs(native) do
    if s.original_mask == mode_bits[s.mode] then
      for _, map in ipairs(maps) do
        if map == live[s] then
          break
        end
        if
          not active[map.callback]
          and map.lhsraw:sub(1, 1) == head
          and bit.band(map.mode_bits, s.original_mask) == 0
        then
          ahead[s] = ahead[s] or {}
          ahead[s][map.lhsraw] = map.mode_bits
        end
      end
    end
  end
  local group = {
    family = family,
    keys = keys,
    active = active,
    primary = primary,
    ahead = ahead,
    oldest = native[1],
  }
  for _, s in pairs(active) do
    if not live[s] then
      return
    end
  end
  for _, anchor in ipairs(native) do
    for _, s in ipairs(keys[anchor.lhs]) do
      if not primary[s] and s.order ~= group then
        vim.fn.mapset(s.mode, false, live[s])
      end
      s.order = group
    end
  end
  for _, s in ipairs(native) do
    vim.fn.mapset(s.mode, false, live[s])
  end
end

-- A direct expansion inherits its old position in the list, including
-- other modes. Replay only live definitions for an affected nowait prefix.
local function sibling_priority(maps, index, ahead, active)
  local lhs = maps[index].lhsraw
  local prefix
  for _, map in ipairs(maps) do
    local key = map.lhsraw
    local s = active[map.callback]
    local saved = s and s.ownership.saved
    if
      (map.nowait == 1 or (saved and saved.nowait == 1))
      and lhs:sub(1, #key) == key
      and (not prefix or #key < #prefix)
    then
      prefix = key
    end
  end
  if not prefix then
    return
  end
  local moved = false
  local higher = {}
  for i = #maps, 1, -1 do
    local map = maps[i]
    if
      i ~= index
      and map.lhsraw:sub(1, #prefix) == prefix
      and not active[map.callback]
      and (i < index or ahead[map.lhsraw] == map.mode_bits)
    then
      if map.lhsrawalt or map.lhsraw:find("[%c\128]") then
        return
      end
      if i > index then
        moved = true
      end
      higher[#higher + 1] = map
    end
  end
  if not moved then
    return
  end
  for _, map in ipairs(higher) do
    vim.fn.mapset(map.mode == " " and "" or map.mode, false, map)
  end
end

local function input_replacement_rank(group, maps, key, index)
  local start, stop = 1, #group.positions + 1
  for i, map in ipairs(maps) do
    local pos = group.positions[group.active[map.callback]]
    if pos then
      if i < index then
        start = math.max(start, pos + 1)
      elseif i > index then
        stop = math.min(stop, pos)
      end
    end
  end
  local rank
  for i = start, #group.positions do
    local s = group.positions[i]
    if s.lhs == key then
      if i >= stop and not rank then
        return
      end
      -- The first surviving proxy can differ from the first native
      -- definition. A widened bind reuses the earliest original position
      -- of the modes it replaces.
      rank = math.min(rank or math.huge, group.rank[s] or math.huge)
    end
  end
  return rank == math.huge and 0 or rank
end

local function restore_separate_modes(group, maps)
  local higher, changed, rank, other = {}, nil, nil, 0
  for i, map in ipairs(maps) do
    if group.active[map.callback] then
      other = other + 1
    elseif group.keys[map.lhsraw] then
      if changed or map.mode ~= (group.family == "" and " " or group.family) then
        return
      end
      changed = map.lhsraw
      if group.positions then
        rank = input_replacement_rank(group, maps, changed, i)
      else
        local peers = group.keys[changed]
        -- Removing the changed key leaves count - 1 slots per row.
        local row = (other - peers.before) / (group.count - 1) + 1
        rank = peers[row] and (group.rank[peers[row]] or 0)
      end
      if rank == nil then
        return
      end
    elseif group.hosts[map.mode] and group.hosts[map.mode][map.lhsraw] then
      higher[#higher + 1] = map
    end
  end
  if not changed then
    return
  end
  for s, pos in pairs(group.rank) do
    if s.lhs ~= changed then
      s.before_split[changed] = rank < pos
      for _, m in ipairs(higher) do
        if m.mode == s.mode then
          s.before_split[m.lhsraw] = group.hosts[m.mode][m.lhsraw] < pos
        end
      end
    end
  end
  for i = #higher, 1, -1 do
    local m = higher[i]
    if group.hosts[m.mode][m.lhsraw] < rank then
      vim.fn.mapset(m.mode, false, m)
    end
  end
end

-- Read the list once before any sibling can split a host replacement.
local function observe_rebind(slot)
  local group = slot.order
  if not group then
    return
  end
  for _, s in pairs(group.active) do
    s.order = nil
  end
  local rank, extra, replacements = {}, math.huge, {}
  local maps = api.nvim_buf_get_keymap(slot.bufnr, group.family)
  if group.rank then
    return restore_separate_modes(group, maps)
  end
  local last = 0
  for i, map in ipairs(maps) do
    local current = group.active[map.callback]
    if current and group.primary[current] then
      last = i
      for _, s in ipairs(group.keys[current.lhs]) do
        if s.original_mask == current.original_mask then
          rank[s] = i
        end
      end
    elseif current then
      extra = math.min(extra, i)
    elseif group.keys[map.lhsraw] and map.mode == (group.family == "" and " " or group.family) then
      replacements[map.lhsraw] = i
    end
  end
  for lhs, i in pairs(replacements) do
    local n = 0
    for _, s in ipairs(group.keys[lhs]) do
      if group.primary[s] then
        n = n + 1
      end
    end
    for _, s in ipairs(group.keys[lhs]) do
      if n == 1 and group.ahead[s] and i < extra and (i < last or s == group.oldest) then
        sibling_priority(maps, i, group.ahead[s], group.active)
      end
      prefix_peers(s, function(peer)
        if rank[peer] and n > 1 then
          peer.before_split[lhs] = i < rank[peer]
        elseif s.original_mask == mode_bits[s.mode] and i > extra then
          peer.before_split[lhs] = true
        end
      end)
    end
  end
end

local function restore_mapping(bufnr, mode, slot)
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  api.nvim_buf_call(bufnr, function()
    observe_rebind(slot)
    local live = local_mapping(slot.key, mode)
    local owns_key = live and live.callback == slot.dispatcher
    if not owns_key then
      slot.ownership.replaced = true
      note_replacement(slot, live)
    end
    -- Rebinding all the original modes replaces the host mapping in
    -- place. Only a narrower remap would have split and promoted it.
    prefix_peers(slot, function(peer)
      local changed, sibling = slot, peer
      if owns_key then
        changed, sibling = peer, slot
      end
      local saved = changed.ownership.saved
      local current = local_mapping(changed.key, mode)
      if current and current.callback ~= changed.dispatcher then
        local prior = sibling.before_split
        local mask = note_replacement(changed, current)
        local original = changed.original_mask or saved.mode_bits
        if original == mode_bits[mode] and not changed.remap then
          -- A single-mode key can move ahead when the host deletes and
          -- recreates it. Preserve known precedence but allow a live promotion.
          if prior[saved.lhsraw] == false then
            prior[saved.lhsraw] = nil
          end
        else
          local split = bit.band(mask, original) ~= original
          prior[saved.lhsraw] = split or prior[saved.lhsraw] == true
        end
      end
    end)
    local priority = owns_key and input_priority(bufnr, mode, slot)
    local paired_key
    local alias = slot.alias
    if alias then
      local live_alias = local_mapping(alias.key, mode)
      local owns_alias = live_alias and live_alias.callback == slot.dispatcher
      if not owns_alias then
        slot.ownership.replaced = true
      end
      local paired = owns_key
        and owns_alias
        and slot.ownership.saved
        and alias.primary
        and alias.primary.lhsraw == slot.ownership.saved.lhsraw
      if owns_key then
        restore_key(bufnr, mode, slot.key, slot.ownership.saved, paired)
      end
      if owns_alias and not paired then
        restore_key(bufnr, mode, alias.key, alias.saved)
      end
    elseif owns_key then
      local primary = slot.saved_primary
      local key = primary and key_notation(primary.lhsraw)
      if key and same_mapping(local_mapping(key, mode), primary) then
        restore_key(bufnr, mode, slot.key)
        restore_key(bufnr, mode, key, primary, true)
        paired_key = primary.lhsraw
      else
        restore_key(bufnr, mode, slot.key, slot.ownership.saved)
      end
    end
    if priority then
      for _, map in ipairs(priority) do
        if map.lhsraw ~= paired_key then
          local changed = slots[bufnr] and slots[bufnr][mode] and slots[bufnr][mode][map.lhsraw]
          if changed and changed.generation and changed.dispatcher ~= map.callback then
            note_replacement(changed, map)
          end
          vim.fn.mapset(mode, false, map)
        end
      end
    end
  end)
end

-- A slot can have many subscribers, but only the current window (or an
-- explicit buffer-wide subscription) may displace a native mapping. Keep
-- the original dictionary across temporary suspensions to detect user edits.
local function remember(slot, mode)
  -- Keep only mapping identity across rebinds. A hidden pane must not
  -- retain other windows' subscribers, widgets or action callbacks.
  slot.ownership = { key = slot.key }
  slot.ownership.saved, slot.saved_primary = snapshot_mapping(slot.key, mode)
  if slot.lhs:find("[%c\128]") then
    local name = slot.lhs:find("\128", 1, true) and key_notation(slot.lhs)
      or literal_notation(slot.lhs)
    local saved, primary = snapshot_mapping(name, mode)
    slot.ownership.alternate = { key = name, saved = saved, primary = primary }
  end
end

local function unchanged(ownership, mode)
  local alternate = ownership.alternate
  return same_mapping(local_mapping(ownership.key, mode), ownership.saved)
    and (not alternate or same_mapping(local_mapping(alternate.key, mode), alternate.saved))
end

local function retire(slot)
  if slot.generation then
    slot.order = nil
    dispatchers[slot.generation] = nil
    slot.generation, slot.dispatcher, slot.pending = nil, nil, nil
  end
end

local function suspend(bufnr, mode, slot)
  if not slot.generation then
    return
  end
  restore_mapping(bufnr, mode, slot)
  retire(slot)
  synced_win, synced_buf = nil, nil
end

local sync_current

local function input_mode(mode)
  mode = mode or vim.fn.mode(1)
  return (mode == "R" or mode == "Rv") and "i" or mode
end

-- A prefix resolved by Neovim belongs to the input stream, even if a
-- callback hands back the mapping before the resulting command executes.
-- Reconcile the receiving window, then return the prefix to native lookup.
local function replay_input_key(generation)
  local key = input_key
  if not key or key.generation ~= generation then
    return
  end
  input_key = nil
  if input_mode() ~= key.mode then
    return
  end
  sync_current()
  key.bufnr = api.nvim_get_current_buf()
  local groups = slots[key.bufnr]
  replaying_key = groups and groups[key.mode] and key or nil
  api.nvim_feedkeys(key.lhs, "im", false)
end

-- <expr> runs under textlock. Return a command for a live subscription
-- and re-check ownership outside textlock before any user code can run.
function M._dispatch(generation, prefix)
  if prefix then
    return replay_input_key(generation)
  end
  local slot = dispatchers[generation]
  if not slot then
    return
  end
  local pending = slot.pending
  slot.pending = nil
  if not pending then
    return
  end
  local winid, entry, bufnr = pending.winid, pending.entry, slot.bufnr
  local function current()
    return slot.generation == generation
      and api.nvim_get_current_win() == winid
      and api.nvim_get_current_buf() == bufnr
      and subscriber(slot, winid) == entry
      and (local_mapping(slot.key, slot.mode) or {}).callback == slot.dispatcher
      and (
        not pending.alias
        or (local_mapping(pending.alias, slot.mode) or {}).callback == slot.dispatcher
      )
  end

  local spec = entry.spec_by_slot[slot]
  local run = spec and (spec.run or spec.fn)
  if not run or not current() then
    return
  end
  -- Selection providers are host code. Each read can invalidate this
  -- dispatch, even if a successor immediately installs the same key.
  local row, count = api.nvim_win_get_cursor(winid)[1], vim.v.count
  local source, widget = entry.source, entry.widget
  if not source and widget and widget.selection_source then
    source = widget:selection_source()
    if not current() then
      return
    end
  end
  local id, item
  if source and source.id_at then
    id = source.id_at(row)
    if not current() then
      return
    end
  end
  if source and source.item_at then
    item = source.item_at(row)
    if not current() then
      return
    end
  end
  run({
    id = id,
    item = item,
    count = count,
    pane = entry.pane,
    bufnr = bufnr,
    winid = winid,
    widget = widget,
    layout = entry.layout,
  })
end

local ignore = api.nvim_replace_termcodes("<Ignore>", true, true, true)

-- Expr callbacks receive escaped lhs bytes, but Neovim escapes the UTF-8
-- continuation byte 0x80 itself when accepting the returned expression.
local escaped = api.nvim_replace_termcodes("\128", true, true, true)
local function activate(bufnr, mode, slot, original_maps)
  if slot.generation or slot.ownership.replaced then
    return
  end
  if not unchanged(slot.ownership, mode) then
    slot.ownership.replaced = true
    return
  end

  -- Each activation can split a combined mapping, or a host rebind can
  -- rejoin previously split modes. Keep the order without holding callbacks.
  slot.original_mask = slot.ownership.saved and slot.ownership.saved.mode_bits
  if slot.original_mask then
    for _, group in pairs(slots[bufnr] or {}) do
      local peer = group[slot.lhs]
      local mask = peer and peer.generation and peer.original_mask
      if mask and bit.band(mask, mode_bits[mode]) ~= 0 then
        slot.original_mask = mask
        break
      end
    end
  end
  slot.order = nil
  slot.remap = nil
  slot.before_split = nil
  local saved = slot.saved_primary or slot.ownership.saved
  if saved then
    slot.before_split = {}
    for _, map in ipairs(original_maps or api.nvim_buf_get_keymap(bufnr, mode)) do
      if map.lhsraw == saved.lhsraw or map.lhsrawalt == saved.lhsraw then
        break
      end
      if map.lhsraw:sub(1, 1) == saved.lhsraw:sub(1, 1) then
        slot.before_split[map.lhsraw] = true
      end
    end
  end
  prefix_peers(slot, function(peer, other)
    -- The first active peer still knows the order before either split.
    if (local_mapping(peer.key, mode) or {}).callback == peer.dispatcher then
      slot.before_split[other.lhsraw] = not peer.before_split[saved.lhsraw]
    end
  end)
  next_generation = next_generation + 1
  local generation = next_generation
  slot.generation = generation
  dispatchers[generation] = slot
  local command = api.nvim_replace_termcodes(
    ("<Cmd>lua require('devon.actions')._dispatch(%d%s)<CR>"):format(
      generation,
      slot.gate and ", true" or ""
    ),
    true,
    true,
    true
  )
  slot.dispatcher = function()
    if generation ~= slot.generation or api.nvim_get_current_buf() ~= bufnr then
      return ignore
    end
    if slot.gate then
      input_key = {
        generation = generation,
        mode = mode,
        lhs = slot.lhs,
        sequence = next_entry,
      }
      return command
    end
    local winid = api.nvim_get_current_win()
    local entry = subscriber(slot, winid)
    local replay = replaying_key
    if
      replay
      and replay.mode == mode
      and replay.bufnr == bufnr
      and vim.startswith(slot.lhs, replay.lhs)
    then
      replaying_key = nil
      if entry and entry.sequence > replay.sequence then
        return ignore
      end
    end
    if not entry then
      -- Non-nested redirects can skip WinEnter entirely. Release first, then
      -- let Neovim remap this very key (including count and register). The
      -- leading Ignore prevents the recursive-map same-prefix exception.
      -- When a user binds the simplified key independently, e.g. <Tab>,
      -- a raw <C-I> reaching us must go back to the raw mapping.
      local replay = slot.lhs
      if slot.ownership.alternate then
        local alias = local_mapping(slot.ownership.alternate.key, mode)
        if not alias or alias.callback ~= slot.dispatcher then
          replay = local_mapping(slot.key, mode).lhsraw
        end
      end
      suspend(bufnr, mode, slot)
      return ignore .. replay:gsub(escaped, "\128")
    end
    -- Only the physical keys still paired when this input arrived belong
    -- to the dispatch. An independently mapped Tab remains independent.
    local alias = slot.alias and slot.alias.key
    slot.pending = {
      winid = winid,
      entry = entry,
      alias = alias and (local_mapping(alias, mode) or {}).callback == slot.dispatcher and alias
        or nil,
    }
    return command
  end
  vim.keymap.set(mode, slot.key, slot.dispatcher, {
    buffer = bufnr,
    expr = true,
    remap = true,
    replace_keycodes = false,
    silent = true,
    nowait = slot.nowait,
    desc = slot.desc,
  })
  -- A separately mapped <Tab> may coexist with <C-I> on newer versions.
  slot.alias = nil
  if
    slot.ownership.alternate
    and local_mapping(slot.key, mode).lhsrawalt
    and (local_mapping(slot.ownership.alternate.key, mode) or {}).callback == slot.dispatcher
  then
    slot.alias = slot.ownership.alternate
  end
  arrange_dispatchers(slot)
end

-- Deleting the only unnamed buffer can reset its contents, mappings and
-- buffer-local variables in place. A rename or veto keeps the same lifetime.
local function current_buffer(bufnr)
  return api.nvim_buf_is_valid(bufnr) and vim.b[bufnr][wipeouts[bufnr].key] == true
end

local input_guards = {}

local function input_positions(group, maps)
  local positions = {}
  for _, map in ipairs(maps) do
    local slot = group.active[map.callback]
    if slot then
      positions[#positions + 1] = slot
      positions[slot] = #positions
    end
  end
  return positions
end

-- Place an inactive mode's native marker before its synthetic sibling,
-- with another inactive key between them. A wider rebind then exposes
-- which one Neovim reused, and the receiving mode keeps its lookup order.
local function separate_input_markers(group, maps, groups)
  local mode = input_mode()
  if mode ~= "i" and mode ~= "c" then
    return
  end
  local native, others, moved = {}, {}, false
  for _, map in ipairs(maps) do
    local slot = group.active[map.callback]
    if slot and slot.mode ~= mode then
      local peer = groups[mode] and groups[mode][slot.lhs]
      if peer and group.rank[slot] and not group.rank[peer] then
        native[#native + 1] = map
        local position, sibling = group.positions[slot], group.positions[peer]
        moved = moved or (sibling and sibling <= position + 1)
      else
        others[#others + 1] = map
      end
    end
  end
  if moved and #others > 0 then
    for i = #others, 1, -1 do
      vim.fn.mapset(others[i].mode, false, others[i])
    end
    for i = #native, 1, -1 do
      vim.fn.mapset(native[i].mode, false, native[i])
    end
    return true
  end
end

local function remember_input_positions(bufnr, groups)
  local placements
  for _, slot in pairs(groups.i or {}) do
    if slot.input_order and slot.generation then
      placements = placements or {}
      local prior = slot.input_order
      if not placements[prior] then
        local group = { family = "!", keys = prior.keys, hosts = prior.hosts, rank = prior.rank }
        group.active = {}
        group.count = 0
        placements[prior] = group
        for _, peers in pairs(group.keys) do
          for _, s in ipairs(peers) do
            if s.generation and s.input_order == prior then
              group.active[s.dispatcher] = s
              group.count = group.count + 1
            end
          end
        end
      end
    end
  end
  if not placements then
    return
  end
  local maps = api.nvim_buf_get_keymap(bufnr, "!")
  for _, group in pairs(placements) do
    group.positions = input_positions(group, maps)
    -- Once a host replacement is visible, only the placement from
    -- before that edit can identify the dispatcher it replaced.
    if #group.positions == group.count then
      if separate_input_markers(group, maps, groups) then
        maps = api.nvim_buf_get_keymap(bufnr, "!")
        group.positions = input_positions(group, maps)
      end
      for _, slot in ipairs(group.positions) do
        slot.order = group
      end
    end
  end
end

local function disarm(bufnr)
  local pending = input_guards[bufnr]
  if not pending then
    return
  end
  input_guards[bufnr] = nil
  for _, slot in ipairs(pending.guards) do
    if current_buffer(bufnr) then
      suspend(bufnr, slot.mode, slot)
    else
      retire(slot)
    end
  end
end

sync_current = function(check_focus)
  local bufnr, winid = api.nvim_get_current_buf(), api.nvim_get_current_win()
  if slots[bufnr] and not current_buffer(bufnr) then
    return
  end
  if check_focus and synced_win == winid and synced_buf == bufnr then
    return
  end
  for target in pairs(input_guards) do
    disarm(target)
  end
  local groups = slots[bufnr]
  if groups then
    -- Process normal and insert mode before restoring a sibling mode
    -- can split a host's combined remap.
    for _, mode in ipairs(mode_order) do
      local group = groups[mode]
      if group then
        for _, slot in vim.spairs(group) do
          if subscriber(slot, winid) then
            activate(bufnr, mode, slot)
          else
            suspend(bufnr, mode, slot)
          end
        end
      end
    end
    remember_input_positions(bufnr, groups)
  end
  synced_win, synced_buf = winid, bufnr
end

local function first_key(key)
  local name = key:match("^<[^>]+>")
  if name and name ~= api.nvim_replace_termcodes(name, true, true, true) then
    return name, key:sub(#name + 1)
  end
  local char = vim.fn.strcharpart(key, 0, 1)
  return literal_notation(char), key:sub(#char + 1)
end

-- mapset restores a local mapping at the front. Never promote a short
-- <nowait> mapping past a longer host mapping that currently wins. In
-- that case the native parser already waits for another key.
local function guard_prefix(bufnr, mode, key)
  local prefix, rest = first_key(key)
  local maps
  while rest ~= "" do
    local short = local_mapping(prefix, mode)
    if not short or short.nowait ~= 1 then
      break
    end
    maps = maps or api.nvim_buf_get_keymap(bufnr, mode)
    local raw = short.lhsraw
    local longer = false
    for _, map in ipairs(maps) do
      if map.lhsraw:sub(1, #raw) == raw then
        longer = #map.lhsraw > #raw
        break
      end
    end
    if not longer then
      break
    end
    local following
    following, rest = first_key(rest)
    prefix = prefix .. following
  end
  return prefix
end

-- A subsequent non-nested autocmd can move the focus without WinEnter.
-- Avoid reserving another window's multi-key mapping while the host may
-- still read raw input. Resolve ownership only when a prefix is pressed.
local function prepare_input(outer_mode, bridge)
  local bufnr = api.nvim_get_current_buf()
  local groups = slots[bufnr]
  if not groups or not current_buffer(bufnr) then
    return
  end
  local mode = input_mode(outer_mode)
  if (mode ~= "i" and mode ~= "c") or not groups[mode] then
    return
  end
  local shared = #vim.fn.win_findbuf(bufnr) >= 2
  for _, slot in vim.spairs(groups[mode]) do
    local order = slot.order
    if not bridge and order and order.immediate and not slot.input_order then
      for _, peer in pairs(order.active) do
        peer.input_order = order
      end
      -- A single window needs no prefix guards. Restore active priority
      -- here, as the shared-window path below does when arming its keys.
      if not shared then
        for _, peer in pairs(order.active) do
          suspend(bufnr, peer.mode, peer)
        end
        sync_current()
      end
    end
  end
  if not shared then
    return
  end
  local previous = input_guards[bufnr]
  if previous and previous.mode == mode and (bridge or not previous.bridge) then
    return previous
  end
  disarm(bufnr)
  local pending = { mode = mode, guards = {}, bridge = bridge }
  local planned = {}
  local function plan(key)
    local lhs = api.nvim_replace_termcodes(key, true, true, true)
    if planned[lhs] then
      return
    end
    local gate = {
      mode = mode,
      key = key,
      lhs = lhs,
      bufnr = bufnr,
      nowait = true,
      subscribers = {},
      gate = true,
    }
    planned[lhs] = true
    pending.guards[#pending.guards + 1] = gate
    remember(gate, mode)
  end
  if not bridge then
    for _, slot in vim.spairs(groups[mode]) do
      suspend(bufnr, mode, slot)
    end
  end
  for _, slot in vim.spairs(groups[mode]) do
    if not slot.ownership.replaced then
      -- A redirecting host callback may inspect or replace either
      -- expression or ordinary mappings. Leave both visible until it
      -- returns. Unclaimed prefixes still need a gate for raw input.
      local prefix = guard_prefix(bufnr, mode, slot.key)
      local full = vim.fn.maparg(slot.key, mode, false, true)
      local short = vim.fn.maparg(prefix, mode, false, true)
      if bridge then
        if not slot.generation and (full.lhs or short.lhs) then
          pending.conflict = pending.conflict or {}
          pending.conflict[slot.lhs:byte()] = true
        end
      elseif full.lhs then
        plan(slot.key)
      end
      if not bridge or not short.lhs then
        plan(prefix)
      end
    end
  end
  local original_maps = #pending.guards > 0 and api.nvim_buf_get_keymap(bufnr, mode) or nil
  for _, gate in ipairs(pending.guards) do
    activate(bufnr, mode, gate, original_maps)
  end
  -- Borrowed prefix maps share the same native snapshot. mapset puts
  -- restored definitions first, so release from lowest priority upward.
  if original_maps then
    local rank = {}
    for i, map in ipairs(original_maps) do
      rank[map.lhsraw] = i
    end
    table.sort(pending.guards, function(a, b)
      local left = a.saved_primary or a.ownership.saved
      local right = b.saved_primary or b.ownership.saved
      return (left and rank[left.lhsraw] or math.huge) > (right and rank[right.lhsraw] or math.huge)
    end)
  end
  if next(pending.guards) or not bridge then
    input_guards[bufnr] = pending
    synced_win, synced_buf = nil, nil
  end
  return pending
end

local pending_prefix
local function release_prefix()
  local head = pending_prefix
  pending_prefix = nil
  if not head then
    return
  end
  local argument
  if head.argument and vim.fn.getchar(1) == head.argument:byte() then
    argument = vim.fn.getcharstr(0)
  end
  if vim.fn.getchar(1) == head.key:byte() then
    local first = vim.fn.getcharstr(0, { simplify = false })
    api.nvim_feedkeys(vim.keycode(key_notation(first)), "im", false)
  end
  if argument then
    api.nvim_feedkeys(argument, "im", false)
  end
end

local function stop_observing_input()
  if key_watcher then
    vim.on_key(nil, key_watcher)
    key_watcher = nil
    -- A redirecting callback may also detach the final subscription.
    -- Return its pending prefix to normal lookup before retiring.
    release_prefix()
  end
end

local cmdline_edits = {
  [vim.keycode("<BS>")] = true,
  [vim.keycode("<Del>")] = true,
  [vim.keycode("<kDel>")] = true,
  [vim.keycode("<S-Insert>")] = true,
}

-- A host command can redirect silently. Waiting for on_key on the next
-- mapping would let Neovim evaluate its expression before we know which
-- window owns it. Preserve just its first key, without a synthetic sentinel
-- visible to getchar(1), and let native lookup consume the suffix once.
local function hold_prefix(mode, conflict, caller)
  local byte = vim.fn.getchar(1)
  local argument
  -- The command can take a raw argument before changing windows. Never
  -- split a possible host mapping to look beyond it.
  if
    not conflict[byte]
    and byte >= 32
    and byte <= 126
    and vim.fn.mapcheck(key_notation(string.char(byte)), mode) == ""
  then
    argument = vim.fn.getcharstr(0)
    byte = vim.fn.getchar(1)
  end
  if conflict[byte] then
    local key = vim.fn.getcharstr(0, { simplify = false })
    local raw = vim.keycode(key_notation(key))
    pending_prefix = {
      key = key,
      raw = raw,
      mode = mode,
      caller = caller,
      argument = argument,
      repeated = vim.fn.getchar(1) == byte,
    }
    api.nvim_feedkeys(raw, "in", false)
  end
  if argument then
    api.nvim_feedkeys(argument, "im", false)
  end
end

-- on_key precedes the CR-terminated payload. Preserve Lua references as
-- opaque decimal strings and leave unrecognized command encodings alone.
local function before_command(mode, key, typed, conflict)
  if typed == "" or key:byte() ~= 0x80 then
    return
  end
  local map = vim.fn.maparg(key_notation(typed), mode, false, true)
  if map.expr ~= 0 then
    return
  end
  local command
  if key == vim.keycode("<Cmd>") and map.rhs then
    command = vim.keycode(map.rhs):sub(#key + 1):match("^([^%c]*\r)")
  end
  if not (map.callback or command) then
    return
  end
  local payload, offset = {}, 1
  while true do
    local byte = vim.fn.getchar(1)
    if command and (byte == 0x80 or byte ~= command:byte(offset)) then
      break
    end
    if byte == 13 then
      payload[#payload + 1] = vim.fn.getcharstr(0)
      hold_prefix(mode, conflict, map.callback)
      break
    end
    if not command and (byte < 48 or byte > 57) then
      break
    end
    -- getchar(1) peeks a byte, but getcharstr consumes a complete character.
    -- Match the encoded RHS, including escaped K_SPECIAL bytes in UTF-8.
    local char = vim.fn.getcharstr(0)
    payload[#payload + 1] = char
    offset = offset + (byte < 128 and 1 or #vim.keycode(char))
  end
  if #payload > 0 then
    api.nvim_feedkeys(table.concat(payload), "in", true)
  end
end

-- Neovim 0.12 also notifies on_key for getchar() from a running mapping.
-- A key read there belongs to the host, regardless of the current window.
local function reading_argument(caller)
  local index = 2
  while true do
    local frame = debug.getinfo(index, "f")
    if not frame then
      return false
    end
    if
      frame.func == caller
      or frame.func == vim.call
      or frame.func == vim.api.nvim_call_function
    then
      return true
    end
    index = index + 1
  end
end

local function observe_input(mode)
  local bufnr = api.nvim_get_current_buf()
  local groups = slots[bufnr]
  mode = input_mode(mode)
  if
    (mode ~= "i" and mode ~= "c")
    or not groups
    or not groups[mode]
    or #vim.fn.win_findbuf(bufnr) < 2
  then
    stop_observing_input()
  elseif not key_watcher then
    key_watcher = vim.on_key(function(key, typed)
      if input_key then
        return
      end
      -- A replay that reached a native key never entered an action
      -- dispatcher. Its subscription cutoff ends with that native key.
      replaying_key = nil
      local current = input_mode()
      local head = pending_prefix
      if head and current ~= head.mode then
        return
      end
      -- A command may leave its argument unread or prepend input. Restore
      -- remapping as soon as the held prefix is next, before Neovim batches
      -- it with the preceding insert text.
      if head and (head.argument == key or typed == "") then
        local queued = vim.fn.getchar(1) == head.key:byte()
        -- A newly doubled prefix can be a prepended copy of the same key.
        -- An original repeat belongs to the user's mapping sequence.
        if key ~= head.key or (queued and not head.repeated) then
          if queued and not reading_argument(head.caller) then
            sync_current(true)
            release_prefix()
          end
          return
        end
      end
      pending_prefix = nil
      if head and key == head.key and typed == "" then
        if reading_argument(head.caller) then
          return
        end
        sync_current(true)
        api.nvim_feedkeys(head.raw, "im", false)
        return ""
      end
      -- A command-line character may trigger host code before the next
      -- mapping executes, but after its lhs or Lua reference was resolved.
      if
        current == "c"
        and (key == typed or key:byte() ~= 0x80 or cmdline_edits[key])
        and vim.fn.exists("#CmdlineChanged") == 1
      then
        prepare_input(current)
      elseif (current == "i" or current == "c") and key ~= typed then
        -- A host mapping can redirect without nested enter events. Cover
        -- unclaimed prefixes, leaving the host's existing maps callable.
        local bridge = prepare_input(current, true)
        if bridge and bridge.conflict then
          before_command(current, key, typed, bridge.conflict)
        end
      end
    end)
  end
end

local function rearm(bufnr)
  if api.nvim_get_current_buf() == bufnr then
    observe_input(input_mode())
    if vim.fn.state("x") ~= "" then
      prepare_input()
    end
  end
end

local function clear_slots(bufnr)
  disarm(bufnr)
  for _, group in pairs(slots[bufnr]) do
    for _, slot in pairs(group) do
      retire(slot)
    end
  end
  local watch = wipeouts[bufnr]
  if current_buffer(bufnr) then
    vim.b[bufnr][watch.key] = nil
  end
  slots[bufnr], wipeouts[bufnr] = nil, nil

  pcall(api.nvim_del_autocmd, watch.id)
  if not next(slots) and focus_watcher then
    api.nvim_del_autocmd(focus_watcher)
    focus_watcher = nil
    synced_win, synced_buf = nil, nil
  end
  observe_input(input_mode())
end

-- A non-nested close or wipe can omit both lifecycle callbacks. Validate
-- handles rather than the displayed buffer: hidden subscriptions are valid.
local function prune_subscriptions()
  local stale = {}
  for bufnr, groups in pairs(slots) do
    if not current_buffer(bufnr) then
      clear_slots(bufnr)
    else
      for _, group in pairs(groups) do
        for _, slot in pairs(group) do
          for id, entry in pairs(slot.subscribers) do
            if id ~= 0 and not api.nvim_win_is_valid(id) then
              stale[entry] = true
            end
          end
        end
      end
    end
  end
  for entry in pairs(stale) do
    entry.detach()
  end
end

local function resume_idle_order()
  local groups = slots[api.nvim_get_current_buf()]
  if not groups or not groups.i then
    return
  end
  local synced = false
  for _, slot in pairs(groups.i) do
    if slot.input_order then
      if not synced then
        sync_current()
        synced = true
      end
      if slot.input_order and slot.generation then
        arrange_dispatchers(slot)
      end
    end
  end
  if not synced then
    return
  end
  for _, mode in ipairs({ "i", "c" }) do
    for _, slot in pairs(groups[mode] or {}) do
      slot.input_order = nil
    end
  end
end

local function watch_focus()
  if focus_watcher then
    return
  end
  local pending = false
  local outer_mode = vim.fn.mode(1)
  local events = {
    "WinEnter",
    "BufEnter",
    "BufAdd",
    "BufNew",
    "BufFilePost",
    -- These can redirect a running input mapping while the host still owns
    -- a conflicting prefix. Protect that prefix at the event boundary.
    "BufReadPost",
    "BufWritePost",
    "CmdUndefined",
    "VimResume",
    "FocusGained",
    "FocusLost",
    "QuickFixCmdPost",
    "DiagnosticChanged",
    "RecordingEnter",
    "RecordingLeave",
    "InsertLeave",
    "CmdlineLeave",
    "BufUnload",
    "BufDelete",
    "BufWipeout",
    "DirChanged",
    "ColorScheme",
    "VimResized",
    "WinResized",
    "WinScrolled",
    "WinClosed",
    "User",
    "OptionSet",
    "ModeChanged",
    "CursorMoved",
    "SafeState",
  }
  focus_watcher = api.nvim_create_autocmd(events, {
    desc = "Select Devon actions for the active window",
    callback = function(event)
      local name = event.event
      -- :normal inside an input mapping temporarily reports Normal mode
      -- (even for ModeChanged), but doesn't leave the outer input session.
      if name == "InsertLeave" or name == "CmdlineLeave" then
        outer_mode = nil
        input_key, replaying_key = nil, nil
        stop_observing_input()
        return
      end
      if name == "ModeChanged" or name == "SafeState" then
        local mode = vim.fn.mode(1)
        if name == "ModeChanged" and mode == "n" then
          resume_idle_order()
        end
        if name == "SafeState" or mode == "i" or mode == "c" or mode == "R" or mode == "Rv" then
          outer_mode = mode
          observe_input(outer_mode)
        end
      end
      if name == "SafeState" then
        pending_prefix = nil
        prune_subscriptions()
        replaying_key = nil
      end
      -- A non-nested redirect may skip both enter events. CursorMoved also
      -- runs between a user mapping and the next key of the same input burst.
      if name == "CursorMoved" or name == "SafeState" then
        sync_current(true)
        return
      end
      if name == "WinEnter" or name == "BufEnter" then
        sync_current()
        observe_input(outer_mode)
      elseif not prepare_input(outer_mode) and name ~= "User" and name ~= "WinClosed" then
        -- Even an unrelated buffer, UI or directory change can redirect the
        -- remaining input. Only User and WinClosed always need a late check.
        return
      end
      if pending then
        return
      end
      pending = true
      vim.schedule(function()
        pending = false
        if focus_watcher ~= event.id then
          return
        end
        -- A waiting handler can still redirect after this scheduled pass.
        if vim.fn.state("x") ~= "" and next(input_guards) then
          return
        end
        -- Later autocmds can redirect without a nested enter event.
        prune_subscriptions()
        sync_current()
      end)
    end,
  })
end

local function watch_wipeout(bufnr, buffer_slots)
  local watch = wipeouts[bufnr] or {}
  watch.id = api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    desc = "Clear Devon action slots",
    callback = function()
      local function verify()
        if slots[bufnr] ~= buffer_slots then
          return
        end
        if not current_buffer(bufnr) then
          clear_slots(bufnr)
          return
        end
        -- A later handler can run scheduled work before the wipeout finishes.
        if vim.fn.state("x") ~= "" then
          local check = vim.uv.new_check()
          if check then
            check:start(function()
              check:close()
              vim.schedule(verify)
            end)
          end
          return
        end
        for _, autocmd in ipairs(api.nvim_get_autocmds({ event = "BufWipeout", buffer = bufnr })) do
          if autocmd.id == watch.id then
            return
          end
        end
        -- A veto can leave the buffer valid after removing its local autocmds.
        watch_wipeout(bufnr, buffer_slots)
      end
      vim.schedule(verify)
    end,
  })
  if not watch.key then
    watch.key = "_devon_actions_" .. watch.id
    while vim.b[bufnr][watch.key] ~= nil do
      watch.key = watch.key .. "_"
    end
    vim.b[bufnr][watch.key] = true
    wipeouts[bufnr] = watch
  end
end

local function key_fragments(spec)
  local fragments = { { text.normalize(spec.key), "DevonKey" } }
  if spec.desc and spec.desc ~= "" then
    fragments[2] = { " " .. text.normalize(spec.desc), "DevonMuted" }
  end
  return fragments
end

---@param specs DevonActionBindingSpec[]
---@param opts? { max?: integer, icons?: DevonIconsSpec }
---@return DevonFragment[]
function M.hints(specs, opts)
  opts = opts or {}
  local icons = theme.resolve_icons(opts.icons)
  local fragments, count = {}, 0
  for _, spec in ipairs(specs) do
    if opts.max and count >= opts.max then
      break
    end
    if spec.hidden ~= true and spec.visible ~= false and spec.desc and spec.desc ~= "" then
      if count > 0 then
        fragments[#fragments + 1] = { icons.hint_sep, "DevonDim" }
      end
      vim.list_extend(fragments, key_fragments(spec))
      count = count + 1
    end
  end
  return fragments
end

local function help_document(specs, width, icons)
  local entries = {}
  for _, spec in ipairs(specs) do
    if spec.hidden ~= true then
      entries[#entries + 1] = key_fragments(spec)
    end
  end
  if #entries == 0 then
    entries[1] = { { "No actions", "DevonMuted" } }
  end

  local gap = 3
  local columns = width >= 60 and #entries > 1 and 2 or 1
  local cell_width = math.floor((width - (columns - 1) * gap) / columns)
  local rows = math.ceil(#entries / columns)
  local fit_opts = { icons = icons, truncate_hl = "DevonDim" }
  local lines = {}
  for row = 1, rows do
    local fragments = text.fit(entries[row], cell_width, fit_opts)
    if entries[row + rows] then
      local used = text.display_width(text.compile(fragments).text)
      fragments[#fragments + 1] = string.rep(" ", cell_width + gap - used)
      vim.list_extend(fragments, text.fit(entries[row + rows], cell_width, fit_opts))
    end
    lines[row] = text.compile(fragments)
  end
  return { lines = lines }
end

local function open_help(specs, opts, transient)
  local window_opts = {
    role = "help",
    title = opts.title or "Actions",
    title_pos = opts.title_pos or "center",
    width = { max = 100 },
    height = opts.height,
    border = opts.border,
    padding = opts.padding,
    icons = opts.icons,
    highlights = opts.highlights,
    client = opts.client,
    zindex_base = opts.zindex_base,
    owner_win = opts.owner_win,
    owner_zindex = opts.owner_zindex,
    avail_width = opts.avail_width,
    avail_height = opts.avail_height,
    help_key = false,
    setup_opts = opts.setup_opts,
  }
  local geometry = style.popup_opts(window_opts, opts.setup_opts)
  if not geometry.fits then
    return nil
  end
  local width = style.resolve_size(opts.width, geometry.inner_width)
  window_opts.width.cells = width
  local padding = math.min(geometry.padding, math.floor((width - 1) / 2))
  local doc = help_document(specs, width - 2 * padding, theme.resolve_icons(opts.icons))
  local edges = style.border_edges(geometry.border)
  local winbar_rows = edges.top == 0 and edges.bottom == 0 and #window_opts.title > 0 and 1 or 0
  window_opts.height = math.min(#doc.lines + winbar_rows, geometry.inner_height)

  local help, writer
  if transient then
    window_opts.on_close = function()
      vim.schedule(function()
        if writer and not help:winid() then
          help:destroy()
        end
      end)
    end
  end
  help = win.new("float", window_opts)
  local bufnr = help:bufnr()
  local destroy = help.destroy
  function help:destroy()
    self:close()
    if writer then
      buf.detach(bufnr, writer)
      writer = nil
    end
    destroy(self)
  end

  local ok, winid = pcall(function()
    local ns = api.nvim_create_namespace("devon.actions.help")
    writer = buf.attach(bufnr, "owned_display", { ns = ns })
    help.reflow_width = function(actual)
      local id = help:winid()
      if not writer or not id or api.nvim_win_get_buf(id) ~= bufnr then
        return
      end
      local pad = math.min(geometry.padding, math.floor((actual - 1) / 2))
      local content = help_document(specs, actual - 2 * pad, theme._measure_icons(opts.icons))
      render.apply(bufnr, ns, content, { padding = pad, highlights = opts.highlights })
    end
    for _, key in ipairs({ "q", "<Esc>" }) do
      vim.keymap.set("n", key, function()
        help:destroy()
      end, { buffer = bufnr, silent = true, desc = "Close action help" })
    end
    local opened = help:open()
    return opened and api.nvim_win_get_buf(opened) == bufnr and opened or nil
  end)
  if not ok or not winid then
    pcall(help.destroy, help)
    if not ok then
      error(winid, 0)
    end
    return nil
  end
  return help
end

---@param specs DevonActionBindingSpec[]
---@param opts? DevonActionHelpOpts
---@return DevonWin?
function M.open_help(specs, opts)
  return open_help(specs, opts or {}, false)
end

---@param bufnr integer
---@param specs DevonActionBindingSpec[]
---@param opts? DevonActionAttachOpts
---@return DevonActionsHandle
function M.attach(bufnr, specs, opts)
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  assert(positive_integer(bufnr) and api.nvim_buf_is_valid(bufnr), "invalid action buffer")
  assert(vim.islist(specs), "action specs must be a list")
  assert(opts == nil or type(opts) == "table", "action options must be a table")
  opts = opts or {}
  assert(
    opts.winid == nil or positive_integer(opts.winid),
    "action winid must be a positive integer"
  )
  local sub_key = opts.winid or 0
  local help_opts = vim.tbl_extend("force", {}, opts)
  local bindings = normalize_bindings(specs, resolve_help_key(bufnr, opts), function()
    open_help(specs, help_opts, true)
  end, opts.help_key ~= nil)
  prune_subscriptions()
  local buffer_slots = slots[bufnr] or {}
  for _, binding in ipairs(bindings) do
    local mode_slots = buffer_slots[binding.mode]
    local slot = mode_slots and mode_slots[binding.lhs]
    if slot then
      assert(not slot.subscribers[sub_key], "duplicate action subscriber for " .. binding.spec.key)
      assert(slot.nowait == binding.nowait, "conflicting nowait for action " .. binding.spec.key)
      binding.slot = slot
    end
  end

  next_entry = next_entry + 1
  local entry = {
    winid = sub_key,
    sequence = next_entry,
    active = opts._active,
    source = opts.source,
    pane = opts.pane,
    widget = opts.widget,
    layout = opts.layout,
    specs = specs,
    spec_by_slot = {},
  }
  local installed = {}
  disarm(bufnr)
  local function detach()
    if slots[bufnr] ~= buffer_slots then
      return
    end
    disarm(bufnr)
    for _, binding in ipairs(installed) do
      local slot, mode = binding.slot, binding.mode
      if slot.subscribers[sub_key] == entry then
        slot.subscribers[sub_key] = nil
        entry.spec_by_slot[slot] = nil
        if next(slot.subscribers) == nil then
          suspend(bufnr, mode, slot)
          buffer_slots[mode][binding.lhs] = nil
          if next(buffer_slots[mode]) == nil then
            buffer_slots[mode] = nil
          end
        elseif
          api.nvim_get_current_buf() == bufnr
          and not subscriber(slot, api.nvim_get_current_win())
        then
          suspend(bufnr, mode, slot)
        end
      end
    end
    if next(buffer_slots) == nil then
      clear_slots(bufnr)
    else
      rearm(bufnr)
    end
  end
  entry.detach = detach
  local ok, err = pcall(function()
    if #bindings == 0 then
      return
    end
    if not slots[bufnr] then
      watch_wipeout(bufnr, buffer_slots)
      slots[bufnr] = buffer_slots
      watch_focus()
    end
    local winid = api.nvim_get_current_win()
    local here = api.nvim_get_current_buf() == bufnr
    -- An inactive, single-view display can be prepared during a prompt
    -- hand-back, even if the user has moved to another buffer.
    local visible = not here and vim.fn.win_findbuf(bufnr)
    api.nvim_buf_call(bufnr, function()
      for _, binding in ipairs(bindings) do
        local slot, mode = binding.slot, binding.mode
        if not slot then
          slot = {
            key = binding.key,
            mode = mode,
            bufnr = bufnr,
            lhs = binding.lhs,
            nowait = binding.nowait,
            desc = binding.spec.desc,
            subscribers = {},
          }
          remember(slot, mode)
          binding.slot = slot
          buffer_slots[mode] = buffer_slots[mode] or {}
          buffer_slots[mode][binding.lhs] = slot
        end
        local prior = opts._mapping_state
        if prior then
          local id = mode .. slot.lhs
          local old = prior[id]
          if
            old
            and old ~= slot.ownership
            and not slot.generation
            and (old.replaced or not unchanged(old, mode))
          then
            slot.ownership.replaced = true
          end
          prior[id] = slot.ownership
        end
        slot.subscribers[sub_key] = entry
        entry.spec_by_slot[slot] = binding.spec
        installed[#installed + 1] = binding
        if
          sub_key == 0
          or (here and winid == sub_key)
          or (visible and #visible == 1 and visible[1] == sub_key)
        then
          activate(bufnr, mode, slot)
        end
      end
    end)
  end)
  if not ok then
    pcall(detach)
    error(err, 0)
  end

  rearm(bufnr)
  return {
    detach = detach,
    open_help = function()
      return M.open_help(entry.specs, help_opts)
    end,
  }
end

return M
