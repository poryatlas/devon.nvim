---@class DevonWindowAPI
---@overload fun(opts?: DevonWinOpts): DevonWin
---@field new fun(opts?: DevonWinOpts): DevonWin

---@class DevonHelpAPI
---@overload fun(specs: DevonActionBindingSpec[], opts?: DevonActionHelpOpts): DevonWin?
---@field attach fun(bufnr: integer, specs: DevonActionBindingSpec[], opts?: DevonActionAttachOpts): DevonActionsHandle

---@class DevonActionsAPI
---@field attach fun(bufnr: integer, specs: DevonActionBindingSpec[], opts?: DevonActionAttachOpts): DevonActionsHandle
---@field open_help fun(specs: DevonActionBindingSpec[], opts?: DevonActionHelpOpts): DevonWin?
---@field hints fun(specs: DevonActionBindingSpec[], opts?: {max?: integer, icons?: DevonIconsSpec}): DevonFragment[]

---@class Devon
---@field layout { new: fun(spec: DevonLayoutSpec): DevonLayout }
---@field win { new: fun(mode: "float"|"split", opts?: DevonWinOpts): DevonWin, popup: fun(opts?: DevonWinOpts): DevonWin, split: fun(opts?: DevonWinOpts): DevonWin }
---@field popup DevonWindowAPI
---@field split DevonWindowAPI
---@field actions DevonActionsAPI
---@field help DevonHelpAPI
---@field table { new: fun(opts: DevonTableOpts): DevonTable }
---@field tree { new: fun(opts?: DevonTreeOpts): DevonTree }
---@field log { new: fun(opts?: DevonLogOpts): DevonLog }
---@field prompt DevonPromptAPI
---@field confirm DevonConfirmAPI
---@field kv { format: fun(items: DevonKvItem[], opts?: DevonKvOpts): DevonDoc }
---@field preview { follow: fun(source: DevonObservedSource, pane: DevonPane, render: DevonPreviewRenderer, opts?: DevonFollowOpts): DevonPreviewController }
---@field setup_opts DevonSetupOpts
local M = {
  api_level = 2,
  features = {
    stable = {
      render = true,
      buf = true,
      guard = true,
      win = true,
      layout = true,
      chrome = true,
      actions = true,
      table = true,
      tree = true,
      log = true,
      prompt = true,
      confirm = true,
      status = true,
      health = true,
      ["preview.follow"] = true,
      ["confirm.preview"] = true,
      ["tree.update_node"] = true,
      ["tree.columns"] = true,
      ["tree.on_expand"] = true,
      kv = true,
      ["log.pause"] = true,
      ["layout.toggle_zoom"] = true,
      ["layout.root"] = true,
      ["status.native_progress"] = true,
    },
    experimental = {
      testing = true,
      ["testing.grid"] = true,
    },
  },
  setup_opts = {},
}

local modules = {
  preview = true,
  theme = true,
  style = true,
  text = true,
  render = true,
  buf = true,
  guard = true,
  chrome = true,
  testing = true,
  health = true,
}

local setup_keys = {
  "border",
  "help_key",
  "zindex_base",
  "notify_sink",
  "on_status_change",
}

---@param feature string
---@return boolean
function M.has(feature)
  return type(feature) == "string"
    and (M.features.stable[feature] == true or M.features.experimental[feature] == true)
end

---@param spec { api?: integer, features?: string[] }
---@return boolean, string?
function M.require(spec)
  if type(spec) ~= "table" then
    return false, "Devon requirements must be a table"
  end
  local api = rawget(spec, "api")
  if api ~= nil and (type(api) ~= "number" or api % 1 ~= 0) then
    return false, "Required Devon API level must be an integer"
  end
  api = api or 0
  if M.api_level < api then
    return false, ("Devon API level %s required (available %s)"):format(api, M.api_level)
  end

  local features = rawget(spec, "features")
  if features ~= nil then
    if type(features) ~= "table" then
      return false, "Required Devon features must be a dense list of strings"
    end
    local count = 0
    for key in next, features do
      if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
        return false, "Required Devon features must be a dense list of strings"
      end
      count = count + 1
    end
    for index = 1, count do
      local feature = rawget(features, index)
      if feature == nil then
        return false, "Required Devon features must be a dense list of strings"
      end
      if type(feature) ~= "string" or feature == "" then
        return false,
          ("Required Devon feature at index %d must be a non-empty string"):format(index)
      end
      if not M.has(feature) then
        return false, ("Devon feature %q is unavailable"):format(feature)
      end
    end
  end
  return true, nil
end

---@param opts? DevonSetupOpts
function M.setup(opts)
  assert(opts == nil or type(opts) == "table", "Devon setup options must be a table")
  opts = opts or {}
  local sink = rawget(opts, "progress_sink")
  assert(
    sink == nil or sink == false or sink == "native" or type(sink) == "function",
    "progress_sink must be a function, 'native' or false"
  )
  for _, key in ipairs({ "notify_sink", "on_status_change" }) do
    local callback = rawget(opts, key)
    assert(callback == nil or type(callback) == "function", key .. " must be a function")
  end

  local setup_opts = M.setup_opts
  for _, key in ipairs(setup_keys) do
    local value = rawget(opts, key)
    if value ~= nil then
      setup_opts[key] = value
    end
  end

  local theme_opts = { highlights = rawget(opts, "highlights"), icons = rawget(opts, "icons") }
  for key, value in pairs(theme_opts) do
    setup_opts[key] = value
  end
  -- Host highlight callbacks can publish progress during setup.
  if sink ~= nil then
    require("devon.status")._configure(setup_opts, sink)
  end
  require("devon.theme").apply_setup(theme_opts)
  M._setup_called = true
end

---@param text string
---@param level? integer
---@param opts? DevonNotifyOpts
function M.notify(text, level, opts)
  return require("devon.status").notify(text, level, opts, M.setup_opts)
end

---@param opts? DevonStatusOpts
---@return string
function M.status(opts)
  return require("devon.status").status(opts)
end

---@return DevonStatusItem[]
function M.status_items()
  return require("devon.status").status_items()
end

---@param opts? { client?: string }
function M.close_all(opts)
  return require("devon.guard").close_all(opts)
end

---@param text string
---@param opts? { register?: string, regtype?: string }
function M.yank(text, opts)
  return require("devon.buf").yank(text, opts)
end

local function with_setup_opts(opts)
  if opts == nil then
    return { setup_opts = M.setup_opts }
  end
  if type(opts) == "table" and opts.setup_opts == nil then
    return vim.tbl_extend("keep", opts, { setup_opts = M.setup_opts })
  end
  return opts
end

local function callable(fields, call)
  return setmetatable(fields, {
    __call = function(_, ...)
      return call(...)
    end,
  })
end

local facades = {
  kv = function()
    return { format = require("devon.text")._format_kv }
  end,
  win = function()
    local win = require("devon.win")
    return {
      new = function(mode, opts)
        return win.new(mode, with_setup_opts(opts))
      end,
      popup = function(opts)
        return win.popup(with_setup_opts(opts))
      end,
      split = function(opts)
        return win.split(with_setup_opts(opts))
      end,
    }
  end,
  popup = function()
    local new = M.win.popup
    return callable({ new = new }, new)
  end,
  split = function()
    local new = M.win.split
    return callable({ new = new }, new)
  end,
  layout = function()
    local layout = require("devon.layout")
    return {
      new = function(spec)
        return layout.new(with_setup_opts(spec))
      end,
    }
  end,
  actions = function()
    local actions = require("devon.actions")
    return {
      hints = actions.hints,
      attach = function(bufnr, specs, opts)
        return actions.attach(bufnr, specs, with_setup_opts(opts))
      end,
      open_help = function(specs, opts)
        return actions.open_help(specs, with_setup_opts(opts))
      end,
    }
  end,
  help = function()
    local actions = M.actions
    return callable({ attach = actions.attach }, actions.open_help)
  end,
}

for _, name in ipairs({ "table", "tree", "log" }) do
  facades[name] = function()
    local widget = require("devon." .. name)
    return {
      new = function(opts)
        return widget.new(with_setup_opts(opts))
      end,
    }
  end
end

for _, name in ipairs({ "prompt", "confirm" }) do
  facades[name] = function()
    local modal = require("devon." .. name)
    local function open(opts, done)
      return modal.open(with_setup_opts(opts), done)
    end
    return callable({ open = open }, open)
  end
end

return setmetatable(M, {
  __index = function(self, key)
    local load_facade = facades[key]
    if load_facade then
      local facade = load_facade()
      rawset(self, key, facade)
      return facade
    end
    if modules[key] then
      return require("devon." .. key)
    end
  end,
})
