local text = require("devon.text")

local api = vim.api
local M = { CANONICAL_TOKENS = {} }

---@class DevonThemeToken
---@field canonical_default string
---@field provenance? "user_preexisting" | "devon_default" | "host_override"
---@field last_written? vim.api.keyset.get_hl_info

---@class DevonTheme
---@field initialized boolean
---@field tokens table<string, DevonThemeToken>
---@field host_highlights? DevonHighlights
---@field host_icons? DevonIconsSpec
---@field diagnostics table[]
---@field augroup_id? integer

---@type DevonTheme
local state = {
  initialized = false,
  tokens = {},
  diagnostics = {},
}
local theme_change_listeners = {}
local icon_sources = setmetatable({}, { __mode = "k" })

local canonical = {
  { "DevonNormal", "NormalFloat" },
  { "DevonBorder", "FloatBorder" },
  { "DevonBorderActive", "DevonAccent" },
  { "DevonTitle", "Title" },
  { "DevonTitleActive", "FloatTitle" },
  { "DevonFooter", "FloatFooter" },
  { "DevonCursorLine", "CursorLine" },
  { "DevonHeader", "Title" },
  { "DevonAccent", "Special" },
  { "DevonKey", "Special" },
  { "DevonDim", "NonText" },
  { "DevonMatch", "Special" },
  { "DevonOk", "DiagnosticOk" },
  { "DevonWarn", "DiagnosticWarn" },
  { "DevonError", "DiagnosticError" },
  { "DevonInfo", "DiagnosticInfo" },
  { "DevonMuted", "Comment" },
  { "DevonStale", "DiagnosticWarn" },
  { "DevonUnknown", "DiagnosticHint" },
  { "DevonEstimated", "DiagnosticInfo" },
  { "DevonMark", "Visual" },
}

for i, entry in ipairs(canonical) do
  local name, link = entry[1], entry[2]
  M.CANONICAL_TOKENS[i] = name
  state.tokens[name] = { canonical_default = link }
end

local function get_hl(name)
  return api.nvim_get_hl(0, { name = name, link = true, create = false })
end

local function snapshot_highlights()
  local bulk = api.nvim_get_hl(0, { link = true })
  local bulk_lower = {}
  for name, def in pairs(bulk) do
    bulk_lower[name:lower()] = def
  end
  local defined = {}
  -- Cleared links can remain in the bulk lookup. Full highlight completion excludes them
  -- and matches case-insensitively even when wildoptions includes "fuzzy".
  for _, name in ipairs(vim.fn.getcompletion("", "highlight")) do
    local key = name:lower()
    if bulk_lower[key] ~= nil then
      defined[key] = true
    end
  end
  local snapshot = {}
  for _, entry in ipairs(canonical) do
    local name = entry[1]
    snapshot[name] = { live = get_hl(name), defined = defined[name:lower()] == true }
  end
  return snapshot
end

local function write_default(name, token, force)
  api.nvim_set_hl(0, name, { link = token.canonical_default, default = true, force = force })
  token.provenance = "devon_default"
  token.last_written = get_hl(name)
end

local function replace_diagnostics(source, entries)
  local diagnostics = state.diagnostics
  for i = #diagnostics, 1, -1 do
    if diagnostics[i].source == source then
      table.remove(diagnostics, i)
    end
  end
  for _, entry in ipairs(entries) do
    entry.source = source
    diagnostics[#diagnostics + 1] = entry
  end
end

local function highlight_attributes(name, spec, diagnostics)
  if type(spec) == "string" then
    return { link = spec }
  end
  if type(spec) ~= "table" then
    diagnostics[#diagnostics + 1] = {
      kind = "invalid_highlight",
      token = name,
      message = name .. " must specify a link or highlight attributes",
    }
    return nil
  end

  local missing = {}
  if (spec.fg ~= nil or spec.foreground ~= nil) and spec.ctermfg == nil then
    missing[#missing + 1] = "ctermfg"
  end
  if (spec.bg ~= nil or spec.background ~= nil) and spec.ctermbg == nil then
    missing[#missing + 1] = "ctermbg"
  end
  if #missing > 0 then
    diagnostics[#diagnostics + 1] = {
      kind = "missing_cterm",
      token = name,
      fields = missing,
      message = name .. " has RGB attributes without " .. table.concat(missing, " and "),
    }
  end

  local attrs = vim.deepcopy(spec)
  -- Replacing Devon's own definition is intentional, even for a default link.
  if attrs.default then
    attrs.force = true
  end
  return attrs
end

local function resolve_host_highlights(diagnostics)
  local spec = state.host_highlights
  if type(spec) == "function" then
    ---@type DevonThemeCtx
    local ctx = {
      get = function(name)
        return api.nvim_get_hl(0, { name = name, link = false, create = false })
      end,
      truecolor = vim.o.termguicolors,
      background = vim.o.background,
      colors_name = vim.g.colors_name,
    }
    local ok, result = pcall(spec, ctx)
    if not ok or type(result) ~= "table" then
      local message = "Highlight callback must return a table"
      if not ok then
        local reason = type(result) == "string" and result or "a " .. type(result) .. " error"
        message = "Highlight callback failed with " .. reason
      end
      diagnostics[#diagnostics + 1] = {
        kind = "highlight_callback",
        message = message,
      }
      return {}
    end
    spec = result
  end

  local overrides = {}
  for name, value in pairs(spec or {}) do
    if state.tokens[name] then
      overrides[name] = highlight_attributes(name, value, diagnostics)
    else
      diagnostics[#diagnostics + 1] = {
        kind = "unknown_token",
        token = name,
        message = "Unknown Devon highlight token " .. tostring(name),
      }
    end
  end
  return overrides
end

local function reconcile_highlights(colorscheme)
  local diagnostics = {}
  local overrides = resolve_host_highlights(diagnostics)
  local snapshot = snapshot_highlights()
  for _, entry in ipairs(canonical) do
    local name = entry[1]
    local token = state.tokens[name]
    local observed = snapshot[name]
    local cleared = colorscheme and not observed.defined
    local owned = token.provenance ~= "user_preexisting"
      and vim.deep_equal(observed.live, token.last_written)

    if cleared or owned then
      local attrs = overrides[name]
      local applied = false
      if attrs then
        local ok, err = pcall(api.nvim_set_hl, 0, name, attrs)
        applied = ok
        if not ok then
          diagnostics[#diagnostics + 1] = {
            kind = "invalid_highlight",
            token = name,
            message = name .. " override failed with " .. tostring(err),
          }
        end
      end
      if applied then
        token.provenance = "host_override"
        token.last_written = get_hl(name)
      elseif token.provenance == "host_override" then
        write_default(name, token, true)
      elseif cleared then
        write_default(name, token)
      end
    else
      token.provenance = "user_preexisting"
    end
  end
  replace_diagnostics("highlights", diagnostics)
  for _, listener in ipairs(theme_change_listeners) do
    listener()
  end
end

---Register an internal listener to run after theme highlights are reconciled.
---@param fn fun()
function M._on_theme_change(fn)
  theme_change_listeners[#theme_change_listeners + 1] = fn
end

-- setcellwidths() has no OptionSet event. Sample it once for all live
-- surfaces at SafeState, and also remember changes seen during explicit paints.
local width_listeners = {}
local width_events, ambiwidth, cellwidths

function M._widths(painting)
  local mode, ranges = vim.o.ambiwidth, vim.fn.getcellwidths()
  if mode ~= ambiwidth or not vim.deep_equal(ranges, cellwidths) then
    ambiwidth, cellwidths = mode, ranges
    for source, refresh in pairs(width_listeners) do
      if source ~= painting then
        refresh(source)
      end
    end
  end
  return mode, ranges
end

function M._watch_widths(source, refresh)
  width_listeners[source] = refresh
  if refresh and not width_events then
    ambiwidth, cellwidths = vim.o.ambiwidth, vim.fn.getcellwidths()
    local function check()
      M._widths()
    end
    width_events = {
      api.nvim_create_autocmd("OptionSet", { pattern = "ambiwidth", callback = check }),
      api.nvim_create_autocmd("SafeState", { callback = check }),
    }
  elseif width_events and not next(width_listeners) then
    for _, id in ipairs(width_events) do
      pcall(api.nvim_del_autocmd, id)
    end
    width_events, ambiwidth, cellwidths = nil, nil, nil
  end
end

function M.ensure_highlights()
  if state.initialized then
    return
  end

  local snapshot = snapshot_highlights()
  for _, entry in ipairs(canonical) do
    local name = entry[1]
    local token = state.tokens[name]
    local observed = snapshot[name]
    if observed.defined then
      token.provenance = "user_preexisting"
    else
      write_default(name, token)
    end
  end

  state.augroup_id = api.nvim_create_augroup("DevonTheme", { clear = true })
  api.nvim_create_autocmd("ColorScheme", {
    group = state.augroup_id,
    callback = function()
      reconcile_highlights(true)
    end,
  })
  state.initialized = true
end

-- Slot, ASCII glyph, Unicode glyph, expected Unicode width, and Nerd Font codepoint.
local icon_slots = {
  { "expanded", "v", "▾", 1, 0xF0D7 },
  { "collapsed", ">", "▸", 1, 0xF0DA },
  { "leaf", " ", " ", 1 },
  { "indent_guide", "  ", "│ ", 2 },
  { "mark", "*", "●", 1, 0xF111 },
  { "truncate", ">", "…", 1 },
  { "separator", "|", "│", 1 },
  { "hint_sep", "  ", " · ", 3 },
  { "prompt", "> ", "❯ ", 2, 0xF054 },
  { "ok", "+", "✓", 1, 0xF058 },
  { "warn", "!", "!", 1, 0xF071 },
  { "error", "x", "✗", 1, 0xF057 },
  { "info", "i", "i", 1, 0xF05A },
  { "loading", "...", "…", 1 },
}

local function icon_preset_and_overrides(spec)
  if type(spec) == "table" then
    return spec.preset, spec
  end
  return spec, {}
end

-- Background reflow must not replace diagnostics from an explicit resolution.
function M._measure_icons(instance_spec)
  local host_spec = type(instance_spec) ~= "string" and state.host_icons or nil
  local host_preset, host_overrides = icon_preset_and_overrides(host_spec)
  local instance_preset, instance_overrides = icon_preset_and_overrides(instance_spec)
  local preset = instance_preset or host_preset or "ascii"

  local icons, widths, diagnostics = {}, {}, {}
  local double = vim.o.ambiwidth == "double"
  for _, entry in ipairs(icon_slots) do
    local name, ascii, unicode, expected_width, nerd = unpack(entry)
    local override = instance_overrides[name] or host_overrides[name]
    local value = ascii
    if override ~= nil then
      value = text.normalize(override)
    elseif preset == "nerd" and nerd then
      value = vim.fn.nr2char(nerd)
      if name == "prompt" then
        value = value .. " "
      end
    elseif preset == "unicode" or preset == "nerd" then
      value = unicode
    end

    local width = text.display_width(value)
    local single_cell = name == "truncate" or name == "separator"
    if
      double
      and preset == "unicode"
      and width > expected_width
      and (override == nil or single_cell or override:find("[\128-\255]") ~= nil)
    then
      diagnostics[#diagnostics + 1] = {
        kind = "unicode_width_fallback",
        slot = name,
        width = width,
        expected_width = expected_width,
        message = "Using ASCII for " .. name .. " due to its width at ambiwidth=double",
      }
      value = ascii
      width = text.display_width(value)
    end
    icons[name], widths[name] = value, width
  end

  local twistie_width = math.max(widths.expanded, widths.collapsed, widths.leaf)
  for _, name in ipairs({ "expanded", "collapsed", "leaf" }) do
    icons[name] = icons[name] .. string.rep(" ", twistie_width - widths[name])
  end
  -- Unmarked rows use spaces matching the resolved mark width, with a minimum of one cell.
  icons.mark = icons.mark .. string.rep(" ", math.max(0, 1 - widths.mark))

  if double and preset == "nerd" and #vim.fn.getcellwidths() == 0 then
    diagnostics[#diagnostics + 1] = {
      kind = "nerd_width_advisory",
      message = "Use vim.fn.setcellwidths() to declare Nerd Font glyph widths for ambiwidth=double",
    }
  end
  return icons, diagnostics
end

---@param instance_spec? DevonIconsSpec
---@return table[]
function M.inspect_icons(instance_spec)
  local _, diagnostics = M._measure_icons(instance_spec)
  return diagnostics
end

---Track explicit icon choices for live widgets and surfaces.
---@param source table
---@param spec? DevonIconsSpec
---@param visible? fun(source: table): boolean
function M._set_active_icons(source, spec, visible)
  icon_sources[source] = spec ~= nil and { spec = spec, visible = visible } or nil
end

function M._inspect_active_icons()
  local by_message = {}
  local function inspect(spec)
    for _, diagnostic in ipairs(M.inspect_icons(spec)) do
      by_message[diagnostic.message] = diagnostic
    end
  end
  inspect(nil)
  for source, entry in pairs(icon_sources) do
    if not entry.visible or entry.visible(source) then
      inspect(entry.spec)
    end
  end
  local diagnostics = vim.tbl_values(by_message)
  table.sort(diagnostics, function(a, b)
    return a.message < b.message
  end)
  return diagnostics
end

---@param instance_spec? DevonIconsSpec
---@return table<string, string>
function M.resolve_icons(instance_spec)
  local icons, diagnostics = M._measure_icons(instance_spec)
  local source = instance_spec == nil and "icons" or "instance_icons"
  replace_diagnostics(source, diagnostics)
  return icons
end

---@param opts? { highlights?: DevonHighlights, icons?: DevonIconsSpec }
function M.apply_setup(opts)
  M.ensure_highlights()
  if not opts then
    return
  end
  if opts.icons ~= nil then
    state.host_icons = vim.deepcopy(opts.icons)
    M.resolve_icons()
  end
  if opts.highlights ~= nil then
    state.host_highlights = vim.deepcopy(opts.highlights)
    reconcile_highlights(false)
  end
end

---@param hl DevonHl
---@param instance_remap? table<string, string>
---@return DevonHl
function M.resolve_hl(hl, instance_remap)
  local remap = instance_remap or {}
  if type(hl) == "string" then
    return remap[hl] or hl
  end
  local result = {}
  for i, name in ipairs(hl) do
    result[i] = remap[name] or name
  end
  return result
end

---@return table[]
function M.diagnostics()
  return vim.deepcopy(state.diagnostics)
end

return M
