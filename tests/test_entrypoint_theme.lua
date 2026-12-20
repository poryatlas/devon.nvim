local console = dofile(vim.fn.fnamemodify(arg[0], ":p:h") .. "/fixture_level2_console.lua")
local api, fn = vim.api, vim.fn
local cases = {}

local canonical_tokens = {
  "DevonNormal",
  "DevonBorder",
  "DevonBorderActive",
  "DevonTitle",
  "DevonTitleActive",
  "DevonFooter",
  "DevonCursorLine",
  "DevonHeader",
  "DevonAccent",
  "DevonKey",
  "DevonDim",
  "DevonMatch",
  "DevonOk",
  "DevonWarn",
  "DevonError",
  "DevonInfo",
  "DevonMuted",
  "DevonStale",
  "DevonUnknown",
  "DevonEstimated",
  "DevonMark",
}

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function devon_highlights()
  return vim.tbl_filter(function(name)
    return name:match("^Devon") ~= nil
  end, fn.getcompletion("Devon", "highlight"))
end

local function editor_state()
  local highlight_names = {}
  for _, name in ipairs(canonical_tokens) do
    highlight_names[name] = fn.hlexists(name)
  end
  return {
    winborder = vim.o.winborder,
    mouse = vim.o.mouse,
    clipboard = vim.o.clipboard,
    input = vim.ui.input,
    select = vim.ui.select,
    notify = vim.notify,
    highlights = devon_highlights(),
    highlight_names = highlight_names,
    autocmds = #api.nvim_get_autocmds({}),
    colorscheme = #api.nvim_get_autocmds({ event = "ColorScheme" }),
  }
end

local function highlight(name)
  return api.nvim_get_hl(0, { name = name, link = true, create = false })
end

local function assert_initialized(colorscheme_before)
  for _, name in ipairs(canonical_tokens) do
    expect(1, fn.hlexists(name), "canonical highlight " .. name)
  end
  expect(#canonical_tokens, #devon_highlights(), "number of Devon highlight groups")
  expect(
    colorscheme_before + 1,
    #api.nvim_get_autocmds({ event = "ColorScheme" }),
    "ColorScheme delta"
  )
  expect(
    1,
    #api.nvim_get_autocmds({ event = "ColorScheme", group = "DevonTheme" }),
    "DevonTheme watcher"
  )
end

local function doc(text, hl)
  return { lines = { { text = text, spans = { { 0, #text, hl = hl } } } } }
end

local function assert_loaded_modules(stage, formatter)
  local loaded = {}
  for name, module in pairs(package.loaded) do
    if type(name) == "string" and name:match("^devon%.") then
      loaded[name] = module
    end
  end
  expect({ ["devon.text"] = formatter }, loaded, stage .. " loaded Devon submodules")
end

function cases.default_statusline()
  -- Reading vim.ui loads the native status provider. Its first visible redraw
  -- on 0.13 registers one Progress listener even without loading Devon.
  vim.o.laststatus = 2
  local before = editor_state()
  local native = vim.o.statusline:find("vim.ui.progress_status", 1, true) ~= nil
  vim.o.columns = 40
  vim.cmd("redraw!")
  local after = editor_state()
  expect(before.autocmds + (native and 1 or 0), after.autocmds, "first native status redraw")
  if native then
    expect(
      1,
      #api.nvim_get_autocmds({ event = "Progress", group = "nvim.ui.progress_status" }),
      "native progress listener"
    )
  end
  vim.o.columns = 80
  vim.cmd("redraw!")
  expect(after, editor_state(), "no duplicate native registration")
  assert(not package.loaded.devon)
end

function cases.pure_entrypoint()
  vim.o.statusline = "Devon test"
  vim.o.winborder = "double"
  vim.o.mouse = ""
  vim.o.clipboard = "unnamed"
  local before = editor_state()
  expect({}, before.highlights, "fresh editor highlights")
  for _, name in ipairs(canonical_tokens) do
    expect(0, before.highlight_names[name], "fresh editor highlight name " .. name)
  end
  assert_loaded_modules("fresh editor")

  local devon = require("devon")
  expect(before, editor_state(), "require must be pure")
  assert_loaded_modules("require")
  expect(console.PUBLIC_LEVEL, devon.api_level, "entrypoint API level")
  expect(true, devon.require({ api = 1, features = { "prompt", "status" } }), "base UI API")
  expect("function", type(devon.has), "has export")
  expect("function", type(devon.yank), "yank export")
  expect(false, devon.has("__unknown__"), "unknown capability")
  expect(true, devon.has("render"), "render capability")
  assert_loaded_modules("has")
  expect(
    true,
    devon.require({ api = 0, features = { "render", "buf", "guard" } }),
    "available API and capabilities"
  )
  expect(true, devon.require({ api = 0 }), "available API level")
  expect(true, devon.require({ features = {} }), "empty feature list")
  local sparse_features = setmetatable({ [2] = "__missing__" }, {
    __index = function()
      error("boom")
    end,
  })
  for _, sample in ipairs({
    { false, "table" },
    { { api = console.PUBLIC_LEVEL + 1 }, "API level" },
    { { api = false }, "integer" },
    { { api = 0.5 }, "integer" },
    { { features = { "__missing__" } }, "unavailable" },
    { { features = { [2] = "__missing__" } }, "dense list" },
    { { features = { render = true } }, "dense list" },
    { { features = "render" }, "dense list" },
    { { features = { "render", "" } }, "non-empty string" },
    { { features = { "render", 1 } }, "non-empty string" },
    { { features = setmetatable({ [2] = "__missing__" }, { __index = { "render" } }) }, "feature" },
    { { features = sparse_features }, "dense list" },
  }) do
    local spec, diagnostic = sample[1], sample[2]
    local ok, message = devon.require(spec)
    local label = "invalid or unsupported requirement " .. vim.inspect(spec)
    expect(false, ok, label)
    assert(type(message) == "string" and message:find(diagnostic, 1, true), label .. " diagnostic")
  end
  expect(before, editor_state(), "capability checks must be pure")
  assert_loaded_modules("capability checks")

  local formatter = devon.text
  expect("table", type(formatter), "text export")
  expect("function", type(formatter.compile), "text.compile export")
  expect("function", type(formatter.fit), "text.fit export")
  local fragments = { "a", { "界", "DevonAccent" }, "x\r\n\t\1\127y" }
  local compiled = formatter.compile(fragments)
  expect("a界x    y", compiled.text, "normalization of CRLF, tab and control bytes")
  expect({ { 1, 4, hl = "DevonAccent" } }, compiled.spans, "CJK span byte range")
  for _, sample in ipairs({ { 0, "" }, { 1, ">" }, { 4, "a界>" }, { 20, compiled.text } }) do
    local fitted = formatter.compile(formatter.fit(fragments, sample[1])).text
    expect(sample[2], fitted, "fitted text at width " .. sample[1])
    assert(fn.strdisplaywidth(fitted) <= sample[1], "fitted text exceeds available cells")
  end
  expect(before, editor_state(), "compile and fit must be pure")
  assert_loaded_modules("compile and fit", formatter)
  expect("", devon.status(), "empty status")
  expect({}, devon.status_items(), "empty progress")
  expect(before, editor_state(), "status queries remain pure")
end

function cases.first_render()
  vim.o.statusline = "Devon test"
  local before = editor_state()
  local devon = require("devon")
  local render = devon.render
  local bufnr = api.nvim_create_buf(false, true)
  local ns = api.nvim_create_namespace("")
  expect(nil, devon.buf.record(bufnr), "first render fixture must be unregistered")
  expect(before, editor_state(), "the editor must be uninitialized before render.apply")

  render.apply(bufnr, ns, doc("ok", "DevonOk"))
  expect(1, #api.nvim_get_autocmds({ event = "BufWipeout", buffer = bufnr }), "one render cleanup")
  expect(before.autocmds + 2, editor_state().autocmds, "one cleanup and one ColorScheme listener")
  expect(canonical_tokens, devon.theme.CANONICAL_TOKENS, "canonical theme catalog")
  assert_initialized(before.colorscheme)
  for _, name in ipairs(canonical_tokens) do
    local definition = highlight(name)
    assert(
      type(definition.link) == "string" and definition.default == true,
      name .. " default link"
    )
  end
  expect({ "ok" }, api.nvim_buf_get_lines(bufnr, 0, -1, true), "first render text")
  local marks = api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  expect(1, #marks, "first render highlight count")
  expect("DevonOk", marks[1][4].hl_group, "first render highlight group")

  render.apply(bufnr, ns, doc("warn", "DevonWarn"))
  expect({ "warn" }, api.nvim_buf_get_lines(bufnr, 0, -1, true), "second render text")
  expect(before.autocmds + 2, editor_state().autocmds, "no duplicate listeners")
  assert_initialized(before.colorscheme)
end

function cases.composed_highlight_refresh()
  local before = editor_state()
  local devon = require("devon")
  local color = 0x245679
  devon.setup({
    highlights = function()
      return { DevonOk = { fg = color, ctermfg = 6 } }
    end,
  })

  local bufnr, ns = api.nvim_create_buf(false, true), api.nvim_create_namespace("")
  local layers = { "Comment", "Identifier", "Type", "DevonOk" }
  -- Overlapping spans with the same priority exercise the composed fallback.
  local line = {
    text = "stack",
    spans = {
      { 0, 5, hl = layers, priority = 100 },
      { 0, 5, hl = layers, priority = 100 },
    },
  }
  devon.render.apply(bufnr, ns, { lines = { line } })

  local composed
  for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })) do
    local name = mark[4].hl_group
    if not vim.tbl_contains(layers, name) then
      composed = name
      break
    end
  end
  assert(composed, "fixture must use a composed highlight group")
  expect(color, highlight(composed).fg, "initial composed highlight color")
  assert_initialized(before.colorscheme)

  color = 0x654321
  api.nvim_exec_autocmds("ColorScheme", { pattern = "devon_test", modeline = false })
  expect(color, highlight(composed).fg, "composed highlights refresh after the host palette")
  assert_initialized(before.colorscheme)
end

local function buffer_state(bufnr)
  return {
    lines = api.nvim_buf_get_lines(bufnr, 0, -1, true),
    tick = api.nvim_buf_get_changedtick(bufnr),
    extmarks = api.nvim_buf_get_extmarks(bufnr, -1, 0, -1, { details = true }),
    modifiable = vim.bo[bufnr].modifiable,
    modified = vim.bo[bufnr].modified,
    filetype = vim.bo[bufnr].filetype,
    undolevels = vim.bo[bufnr].undolevels,
  }
end

function cases.denied_renders()
  local devon = require("devon")
  local render, buf = devon.render, devon.buf
  for _, mode in ipairs({ "unregistered locked", "borrowed_readonly", "decoration-only" }) do
    local bufnr = api.nvim_create_buf(false, true)
    local ns, foreign = api.nvim_create_namespace(""), api.nvim_create_namespace("")
    api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller text" })
    api.nvim_buf_set_extmark(bufnr, foreign, 0, 1, {})
    if mode == "unregistered locked" then
      vim.bo[bufnr].modifiable = false
    elseif mode == "borrowed_readonly" then
      buf.attach(bufnr, mode, { role = "code" })
    else
      buf.attach_decor(bufnr, ns)
      api.nvim_buf_set_extmark(bufnr, ns, 0, 2, {})
    end
    local before, buffer_before = editor_state(), buffer_state(bufnr)
    expect({}, before.highlights, mode .. " fixture must be uninitialized")
    expect(0, before.colorscheme, mode .. " fixture ColorScheme count")
    for _, text in ipairs({ "caller text", "new 界 text" }) do
      local ok = pcall(render.apply, bufnr, ns, doc(text, "DevonOk"))
      expect(false, ok, mode .. " render must error for " .. text)
      expect(buffer_before, buffer_state(bufnr), mode .. " buffer must stay intact")
      expect(
        before,
        editor_state(),
        mode .. " render must not initialize theme or register autocmds"
      )
    end
  end
end

local function assert_initial_setup(setup)
  local before = editor_state()
  local devon = require("devon")
  expect(before, editor_state(), "editor state before first setup")
  setup(devon)
  assert_initialized(before.colorscheme)
  expect(before.winborder, vim.o.winborder, "setup must preserve the global winborder")
end

function cases.setup_no_arguments()
  assert_initial_setup(function(devon)
    devon.setup()
  end)
end

function cases.setup_empty_table()
  assert_initial_setup(function(devon)
    devon.setup({})
  end)
end

function cases.setup_border_only()
  assert_initial_setup(function(devon)
    devon.setup({ border = "single" })
  end)
end

local function user_highlight_fixture()
  api.nvim_set_hl(0, "DevonHeader", { link = "ErrorMsg" })
  api.nvim_set_hl(0, "DevonDim", { fg = "#123456", ctermfg = 4 })
  api.nvim_set_hl(0, "DevonAccent", {})
  api.nvim_set_hl(0, "DevonKey", { fg = "#abcdef", ctermfg = 2 })
  vim.cmd.highlight("clear DevonKey")

  local live = api.nvim_get_hl(0, { link = true })
  assert(
    type(live.DevonAccent) == "table" and next(live.DevonAccent) == nil,
    "explicit-empty fixture"
  )
  expect(nil, live.DevonKey, "cleared highlight must be absent from the bulk lookup")
  expect(0, fn.hlexists("DevonOk"), "absent highlight fixture")
  return { DevonHeader = live.DevonHeader, DevonDim = live.DevonDim, DevonAccent = live.DevonAccent }
end

local function assert_user_highlights(protected)
  local live = api.nvim_get_hl(0, { link = true })
  for _, name in ipairs(canonical_tokens) do
    if protected[name] then
      expect(protected[name], live[name], "protected user highlight " .. name)
    end
  end
end

function cases.setup_with_preexisting_highlights()
  local protected = user_highlight_fixture()
  local before = editor_state()
  local devon = require("devon")
  devon.setup({
    highlights = {
      DevonAccent = "String",
      DevonHeader = "String",
      DevonDim = "String",
      DevonKey = "Identifier",
      DevonOk = "String",
    },
  })
  expect("Identifier", highlight("DevonKey").link, "host override for a cleared token")
  expect("String", highlight("DevonOk").link, "host override for an absent token")
  assert_user_highlights(protected)
  assert_initialized(before.colorscheme)
end

function cases.setup_with_cleared_default_link()
  api.nvim_set_hl(0, "DevonKey", { link = "ErrorMsg", default = true })
  vim.cmd.highlight("clear DevonKey")
  expect("ErrorMsg", highlight("DevonKey").link, "retained default link after clearing")

  require("devon").setup({ highlights = { DevonKey = "String" } })
  expect("String", highlight("DevonKey").link, "host override for the cleared default link")
end

function cases.setup_preserves_lowercase_highlight_with_fuzzy_completion()
  vim.opt.wildoptions:append("fuzzy")
  api.nvim_set_hl(0, "devonaccent", { link = "ErrorMsg" })
  expect("ErrorMsg", highlight("DevonAccent").link, "case-insensitive highlight fixture")

  require("devon").setup({ highlights = { DevonAccent = "String" } })

  expect("ErrorMsg", highlight("DevonAccent").link, "host setup preserves the lowercase group")
end

local function merged_setup_options(devon)
  -- US1 precedes the window and action consumers of the stored entrypoint options.
  local opts = rawget(devon, "setup_opts")
  for index = 1, debug.getinfo(devon.setup, "u").nups do
    local name, value = debug.getupvalue(devon.setup, index)
    if name == "setup_opts" then
      return value
    end
    if type(value) == "table" then
      opts = opts or rawget(value, "setup_opts")
    end
  end
  return assert(opts, "entrypoint must store merged setup_opts")
end

function cases.setup_merges_top_level()
  local devon = require("devon")
  devon.setup({ border = "single", help_key = "gH", zindex_base = 54 })
  devon.setup({ zindex_base = 57 })
  devon.setup()

  local merged = merged_setup_options(devon)
  expect("single", merged.border, "omitted host border")
  expect("gH", merged.help_key, "omitted host help key")
  expect(57, merged.zindex_base, "replaced host zindex base")
end

function cases.late_setup()
  vim.o.background = "light"
  vim.o.termguicolors = true
  vim.g.colors_name = "t008_first_scheme"
  local protected = user_highlight_fixture()
  local before = editor_state()
  local devon = require("devon")
  local theme = devon.theme
  local bufnr, ns = api.nvim_create_buf(false, true), api.nvim_create_namespace("")
  devon.render.apply(bufnr, ns, doc("standalone", "DevonOk"))

  local defaults = api.nvim_get_hl(0, { link = true })
  expect("Special", defaults.DevonKey.link, "canonical default for a cleared token")
  expect(true, defaults.DevonKey.default, "cleared token must receive a default link")
  expect(true, defaults.DevonOk.default, "absent token must receive a default link")
  assert_user_highlights(protected)

  api.nvim_set_hl(0, "DevonWarn", { fg = "#ff0000", ctermfg = 1 })
  protected.DevonWarn = highlight("DevonWarn")
  local overrides = {
    DevonOk = "String",
    DevonError = { fg = "#00ff00", ctermfg = 2 },
    DevonKey = "Identifier",
    DevonAccent = "Normal",
    DevonHeader = "Normal",
    DevonDim = "Normal",
    DevonWarn = "Normal",
  }
  devon.setup({ border = "single", help_key = "gH", highlights = overrides })
  expect("String", highlight("DevonOk").link, "late host link override")
  expect(0x00ff00, highlight("DevonError").fg, "late host RGB override")
  expect(2, highlight("DevonError").ctermfg, "late host terminal color")
  expect("Identifier", highlight("DevonKey").link, "late host override of formerly cleared token")
  assert_user_highlights(protected)

  devon.setup({ zindex_base = 57 })
  devon.setup()
  expect("String", highlight("DevonOk").link, "omitted highlight spec")

  api.nvim_set_hl(0, "T008ThemeSource", { fg = "#245679", ctermfg = 6 })
  api.nvim_set_hl(0, "T008ThemeLink", { link = "T008ThemeSource" })
  local contexts = {}
  local fail_derivation = false
  devon.setup({
    highlights = function(ctx)
      if fail_derivation then
        error("T008 derivation failed")
      end
      local color = ctx.get("T008ThemeLink")
      contexts[#contexts + 1] = { ctx.truecolor, ctx.background, ctx.colors_name, color }
      return {
        DevonOk = ctx.truecolor and "Identifier" or "Comment",
        DevonInfo = { fg = color.fg, ctermfg = color.ctermfg },
        DevonWarn = "ErrorMsg",
        DevonMark = ctx.truecolor and "Search" or "IncSearch",
      }
    end,
  })
  local source = api.nvim_get_hl(0, { name = "T008ThemeLink", link = false, create = false })
  expect({ { true, "light", "t008_first_scheme", source } }, contexts, "initial DevonThemeCtx")
  expect("Identifier", highlight("DevonOk").link, "derived host link")
  expect(0x245679, highlight("DevonInfo").fg, "derived host RGB")
  expect(6, highlight("DevonInfo").ctermfg, "derived host cterm fallback")
  expect(defaults.DevonError, highlight("DevonError"), "removed host attribute override")
  expect(defaults.DevonKey, highlight("DevonKey"), "removed host link override")

  expect("Search", highlight("DevonMark").link, "owned derived link before external edit")
  api.nvim_set_hl(0, "DevonMark", { link = "Question" })
  protected.DevonMark = highlight("DevonMark")
  vim.o.termguicolors = false
  vim.g.colors_name = "t008_next_scheme"
  api.nvim_exec_autocmds("ColorScheme", { pattern = vim.g.colors_name, modeline = false })
  expect(2, #contexts, "ColorScheme must derive host highlights once")
  expect({ false, "light", "t008_next_scheme", source }, contexts[2], "updated DevonThemeCtx")
  expect("Comment", highlight("DevonOk").link, "ColorScheme must reconcile owned tokens")
  assert_user_highlights(protected)
  assert_initialized(before.colorscheme)

  expect(0, #theme.diagnostics(), "valid host palette diagnostics")
  fail_derivation = true
  api.nvim_exec_autocmds("ColorScheme", { pattern = vim.g.colors_name, modeline = false })
  assert(#theme.diagnostics() > 0, "throwing highlight callback must record a diagnostic")
  expect(defaults.DevonOk, highlight("DevonOk"), "failed callback must restore the default link")
  expect(
    defaults.DevonInfo,
    highlight("DevonInfo"),
    "failed callback must restore the default attrs"
  )
  assert_user_highlights(protected)

  devon.setup({ highlights = overrides })
  expect("String", highlight("DevonOk").link, "host override after callback failure")
  devon.setup({ highlights = {} })
  for _, token in ipairs({ "DevonOk", "DevonError", "DevonKey" }) do
    expect(defaults[token], highlight(token), "withdrawing the host override for " .. token)
  end
  assert_user_highlights(protected)
  assert_initialized(before.colorscheme)

  local groups = api.nvim_get_hl(0, { link = true })
  local remap = { DevonOk = "String", DevonWarn = "WarningMsg" }
  expect("String", theme.resolve_hl("DevonOk", remap), "single remapped token")
  expect(
    { "String", "Normal", "WarningMsg" },
    theme.resolve_hl({ "DevonOk", "Normal", "DevonWarn" }, remap),
    "ordered remapped stack"
  )
  expect(
    groups,
    api.nvim_get_hl(0, { link = true }),
    "instance remapping must preserve global highlights"
  )
end

function cases.missing_cterm_diagnostic()
  local devon = require("devon")
  expect(0, #devon.theme.diagnostics(), "initial highlight diagnostics")
  devon.setup({
    highlights = {
      DevonOk = { fg = "#00ff00" },
      DevonWarn = { foreground = "#ffcc00", background = "#110022" },
    },
  })
  expect(0x00ff00, highlight("DevonOk").fg, "RGB override without terminal fallback")
  expect(0xffcc00, highlight("DevonWarn").fg, "RGB foreground alias")
  expect(0x110022, highlight("DevonWarn").bg, "RGB background alias")
  local missing = {}
  for _, diagnostic in ipairs(devon.theme.diagnostics()) do
    if diagnostic.kind == "missing_cterm" then
      missing[diagnostic.token] = diagnostic.fields
    end
  end
  expect(
    { DevonOk = { "ctermfg" }, DevonWarn = { "ctermfg", "ctermbg" } },
    missing,
    "missing cterm fallbacks"
  )
end

function cases.unknown_highlight_diagnostic()
  local devon = require("devon")
  expect(0, #devon.theme.diagnostics(), "initial highlight diagnostics")
  local token = "DevonNotACanonicalToken"
  devon.setup({ highlights = { [token] = "String" } })
  expect(0, fn.hlexists(token), "unknown highlight key must be ignored")
  assert(#devon.theme.diagnostics() > 0, "unknown highlight key must be diagnosed")
end

function cases.throwing_setup_callback()
  local devon = require("devon")
  devon.setup()
  local default = highlight("DevonOk")
  devon.setup({ highlights = { DevonOk = "String" } })
  expect("String", highlight("DevonOk").link, "host override before failing setup")
  devon.setup({
    highlights = function()
      error("T008 setup derivation failed")
    end,
  })
  expect(default, highlight("DevonOk"), "failed setup callback must restore canonical defaults")
  assert(#devon.theme.diagnostics() > 0, "failed setup callback must be diagnosed")
end

local icon_slots = {
  { "expanded", ascii = "v", unicode = "▾", nerd = fn.nr2char(0xF0D7) },
  { "collapsed", ascii = ">", unicode = "▸", nerd = fn.nr2char(0xF0DA) },
  { "leaf", ascii = " ", unicode = " ", nerd = " " },
  { "indent_guide", ascii = "  ", unicode = "│ ", nerd = "│ " },
  { "mark", ascii = "*", unicode = "●", nerd = fn.nr2char(0xF111) },
  { "truncate", ascii = ">", unicode = "…", nerd = "…" },
  { "separator", ascii = "|", unicode = "│", nerd = "│" },
  { "hint_sep", ascii = "  ", unicode = " · ", nerd = " · " },
  { "prompt", ascii = "> ", unicode = "❯ ", nerd = fn.nr2char(0xF054) .. " " },
  { "ok", ascii = "+", unicode = "✓", nerd = fn.nr2char(0xF058) },
  { "warn", ascii = "!", unicode = "!", nerd = fn.nr2char(0xF071) },
  { "error", ascii = "x", unicode = "✗", nerd = fn.nr2char(0xF057) },
  { "info", ascii = "i", unicode = "i", nerd = fn.nr2char(0xF05A) },
  { "loading", ascii = "...", unicode = "…", nerd = "…" },
}

local function preset_icons(preset)
  local icons = {}
  for _, slot in ipairs(icon_slots) do
    icons[slot[1]] = slot[preset]
  end
  return icons
end

local function assert_icons(expected, actual, label)
  for _, slot in ipairs(icon_slots) do
    local name = slot[1]
    local context = label .. " " .. name
    expect(expected[name], actual[name], context .. " glyph")
    expect(
      fn.strdisplaywidth(expected[name]),
      fn.strdisplaywidth(actual[name]),
      context .. " width"
    )
  end
  local width = fn.strdisplaywidth(actual.expanded)
  expect(width, fn.strdisplaywidth(actual.collapsed), label .. " collapsed width")
  expect(width, fn.strdisplaywidth(actual.leaf), label .. " leaf width")
end

local function assert_mark_width(theme, icons, width)
  expect(width, fn.strdisplaywidth(icons.mark), "mark width")
  local spaces = string.rep(" ", width)
  local blank = theme.resolve_icons({ mark = spaces })
  expect(spaces, blank.mark, "unmarked slot")
  expect(width, fn.strdisplaywidth(blank.mark), "unmarked slot width")
end

function cases.icon_presets()
  vim.o.ambiwidth = "single"
  local devon = require("devon")
  local theme = devon.theme
  assert_icons(preset_icons("ascii"), theme.resolve_icons(), "default preset")
  for _, preset in ipairs({ "ascii", "unicode", "nerd" }) do
    devon.setup({ icons = preset })
    local icons = theme.resolve_icons()
    assert_icons(preset_icons(preset), icons, preset)
    assert_mark_width(theme, icons, 1)
  end

  devon.setup({ icons = { preset = "unicode", expanded = "!", separator = "::" } })
  local host = preset_icons("unicode")
  host.expanded, host.separator = "!", "::"
  assert_icons(host, theme.resolve_icons(), "host partial Unicode preset")
  devon.setup({ border = "single" })
  assert_icons(host, theme.resolve_icons(), "omitted host icons")

  local instance = theme.resolve_icons({ expanded = "+++" })
  expect("+++", instance.expanded, "instance icon override")
  expect(host.separator, instance.separator, "instance inherits host icon override")
  expect(host.prompt, instance.prompt, "instance inherits resolved host preset")
  expect("▸", instance.collapsed:gsub(" ", ""), "instance retains the collapsed glyph")
  expect(3, fn.strdisplaywidth(instance.collapsed), "instance pads the collapsed slot")
  expect(3, fn.strdisplaywidth(instance.leaf), "instance pads the leaf slot")

  local with_preset = theme.resolve_icons({ preset = "ascii", expanded = "+" })
  expect("+", with_preset.expanded, "instance override wins over host override")
  expect(">", with_preset.collapsed, "instance preset supplies the default glyph")
  expect(host.separator, with_preset.separator, "instance preset preserves unrelated host override")
  assert_icons(host, theme.resolve_icons(), "instance resolution preserves host icons")

  devon.setup({ icons = { expanded = "+" } })
  local replacement = preset_icons("ascii")
  replacement.expanded = "+"
  assert_icons(
    replacement,
    theme.resolve_icons(),
    "replacement host icons use their own default preset"
  )
end

function cases.unicode_ambiwidth()
  local devon = require("devon")
  local custom = { preset = "unicode", truncate = "·" }
  vim.o.ambiwidth = "single"
  expect("·", devon.theme.resolve_icons(custom).truncate, "custom Unicode glyph at single width")
  local single_widths = {}
  for _, slot in ipairs(icon_slots) do
    single_widths[slot[1]] = fn.strdisplaywidth(slot.unicode)
  end
  expect(3, single_widths.hint_sep, "Unicode hint separator at ambiwidth=single")
  vim.o.ambiwidth = "double"
  expect(4, fn.strdisplaywidth(" · "), "Unicode hint separator at ambiwidth=double")

  local expected = {}
  for _, slot in ipairs(icon_slots) do
    local name = slot[1]
    expected[name] = fn.strdisplaywidth(slot.unicode) > single_widths[name] and slot.ascii
      or slot.unicode
  end
  devon.setup({ icons = "unicode" })
  local icons = devon.theme.resolve_icons()
  assert(#devon.theme.diagnostics() > 0, "widened Unicode slots must be diagnosed")
  assert_icons(expected, icons, "Unicode ambiwidth=double")
  assert_mark_width(devon.theme, icons, 1)
  expect(">", devon.theme.resolve_icons(custom).truncate, "widened custom Unicode glyph fallback")
  expect("double", vim.o.ambiwidth, "Unicode resolution must preserve ambiwidth")
end

local function assert_nerd_ambiwidth(with_cell_widths)
  vim.o.ambiwidth = "double"
  local ranges = with_cell_widths and { { 0xF000, 0xF2FF, 1 } } or {}
  fn.setcellwidths(ranges)
  expect(#ranges, #fn.getcellwidths(), "Nerd Font cell width ranges")

  local devon = require("devon")
  devon.setup({ icons = "nerd" })
  local theme = devon.theme
  local icons = theme.resolve_icons()
  local diagnostics = theme.diagnostics()
  local width = with_cell_widths and 1 or 2
  local expected = preset_icons("nerd")
  expected.leaf = string.rep(" ", width)
  assert_icons(expected, icons, "Nerd Font ambiwidth=double")
  expect(width, fn.strdisplaywidth(icons.expanded), "Nerd Font private-use glyph width")
  if with_cell_widths then
    expect(0, #diagnostics, "Nerd Font with cell widths must not report an advisory")
  else
    local advisory = diagnostics[1]
    expect("nerd_width_advisory", advisory and advisory.kind, "host Nerd Font advisory")
    assert_icons(preset_icons("ascii"), theme.resolve_icons("ascii"), "instance ASCII preset")
    expect(diagnostics, theme.diagnostics(), "instance resolution preserves the host advisory")
  end
  assert_mark_width(theme, icons, width)
  expect("double", vim.o.ambiwidth, "Nerd Font resolution must preserve ambiwidth")
  expect(ranges, fn.getcellwidths(), "Nerd Font resolution must preserve cell width ranges")
end

function cases.nerd_ambiwidth_advisory()
  assert_nerd_ambiwidth(false)
end

function cases.nerd_ambiwidth_with_cell_widths()
  assert_nerd_ambiwidth(true)
end

function cases.style_resolution()
  vim.o.winborder = ""
  local before = editor_state()
  local style = require("devon").style
  expect("rounded", style.resolve_border({}, {}), "fallback when global winborder is empty")
  expect(before, editor_state(), "style fallback must be pure")

  vim.o.winborder = "shadow"
  before = editor_state()
  expect("shadow", style.resolve_border({}, {}), "global winborder fallback")
  expect("single", style.resolve_border({}, { border = "single" }), "host border precedence")
  expect(
    "double",
    style.resolve_border({ border = "double" }, { border = "single" }),
    "instance border precedence"
  )
  expect(
    "none",
    style.resolve_border({ border = "double" }, { border = "single" }, true),
    "structural border"
  )

  local asymmetric = { "", { "-", "FloatBorder" }, "+", "|", "", "", "", "" }
  expect(asymmetric, style.resolve_border({ border = asymmetric }, {}), "custom instance border")
  for _, sample in ipairs({
    { "none", { 0, 0, 0, 0 } },
    { "single", { 1, 1, 1, 1 } },
    { "rounded", { 1, 1, 1, 1 } },
    { "double", { 1, 1, 1, 1 } },
    { "shadow", { 0, 1, 1, 0 } },
    { asymmetric, { 1, 1, 0, 0 } },
  }) do
    local edges = style.border_edges(sample[1])
    local occupied = { edges.top, edges.right, edges.bottom, edges.left }
    expect(sample[2], occupied, "occupied border edges for " .. vim.inspect(sample[1]))
  end

  expect(12, style.resolve_size(12, 40), "fixed size")
  expect(4, style.resolve_size(12, 4), "fixed size clamped to available cells")
  expect(13, style.resolve_size("auto", 40, 13), "auto uses the role default")
  expect(6, style.resolve_size("auto", 6, 13), "auto role default clamped to available cells")
  local ratio = { ratio = 0.5, min = 6, max = 20 }
  expect(10, style.resolve_size(ratio, 20), "proportional size")
  expect(20, style.resolve_size(ratio, 80), "proportional size capped at max")
  expect(6, style.resolve_size(ratio, 8), "proportional size lifted to min")
  expect(4, style.resolve_size(ratio, 4), "min clamped down to available cells")
  expect(8, style.resolve_size({ cells = 8, min = 6, max = 12 }, 40), "size in cells")

  for _, sample in ipairs({
    { "layout", 50 },
    { "prompt", 60 },
    { "composer", 65 },
    { "confirm", 70 },
    { "select", 70 },
    { "help", 80 },
  }) do
    expect(sample[2], style.resolve_zindex(sample[1], {}, {}), sample[1] .. " zindex")
  end
  expect(54, style.resolve_zindex("layout", {}, { zindex_base = 54 }), "host zindex base")
  expect(
    55,
    style.resolve_zindex("layout", { zindex_base = 55 }, { zindex_base = 54 }),
    "instance zindex base"
  )
  local elevated = style.resolve_zindex("prompt", {}, {}, 92)
  assert(elevated > 92 and elevated < 100, "modal zindex must sit above its owner and below 100")
  assert(
    style.resolve_zindex("help", { zindex_base = 98 }, {}, 98) < 100,
    "zindex must stay below 100"
  )
  expect(before, editor_state(), "style resolution must preserve editor state")
end

function cases.style_geometry()
  vim.o.statusline = "Devon test"
  vim.o.winborder = "shadow"
  vim.o.cmdheight, vim.o.laststatus, vim.o.showtabline = 1, 2, 0
  local before = editor_state()
  local windows = api.nvim_list_wins()
  local style = require("devon").style

  for _, size in ipairs({
    { 40, 12 },
    { 60, 20 },
    { 80, 24 },
    { 70, 55 },
    { 120, 40 },
    { 220, 65 },
    { 320, 80 },
  }) do
    local cols, lines = size[1], size[2]
    vim.o.columns, vim.o.lines = cols, lines
    local popup = style.popup_opts({ border = "double" }, {})
    local label = ("%dx%d float"):format(cols, lines)
    expect(true, popup.fits, label .. " fit")
    expect(false, popup.degraded_border, label .. " border rescue")
    expect("double", popup.border, label .. " resolved border")
    expect("double", popup.config.border, label .. " explicit native border")
    assert(
      popup.inner_width > 0 and popup.inner_height > 0,
      label .. " must have positive interior"
    )
    assert(popup.config.width <= math.min(cols - 2, 180), label .. " width must fit")
    assert(popup.config.height <= math.min(lines - 2, 60), label .. " height must fit")
  end

  local code_popup = style.popup_opts({ role = "code" }, {})
  expect("code", code_popup.role, "popup code role")
  expect("inherit", code_popup.win_opts, "code popup inherits native window options")
  local inherit_popup = style.popup_opts({ role = "panel", win_opts = "inherit" }, {})
  expect("inherit", inherit_popup.win_opts, "explicit popup window inheritance")
  local split = style.split_opts({
    position = "left",
    width = 14,
    role = "code",
    border = "single",
    title = "Title",
    footer = "Footer",
  }, {})
  expect(true, split.fits, "ordinary split fit")
  expect("left", split.position, "split position")
  expect(14, split.width, "split width")
  expect("code", split.role, "split code role")
  expect("inherit", split.win_opts, "code split inherits native window options")
  for _, key in ipairs({ "border", "title", "footer" }) do
    expect(nil, split[key], "split must exclude float-only " .. key)
  end
  local inherit_split = style.split_opts({ role = "panel", win_opts = "inherit" }, {})
  expect("inherit", inherit_split.win_opts, "explicit split window inheritance")

  -- Constrained available rectangles are valid even when the TUI cannot be this small.
  vim.o.cmdheight, vim.o.laststatus, vim.o.showtabline = 0, 0, 0
  local tiny_opts = { border = "single", width = 1, height = 1, padding = 0 }
  local function tiny(cols, rows, opts)
    local geometry = { avail_width = cols, avail_height = rows }
    return style.popup_opts(vim.tbl_extend("force", opts, geometry))
  end
  local constrained = tiny(3, 3, tiny_opts)
  expect(true, constrained.fits, "bordered 1x1 interior fit")
  expect(false, constrained.degraded_border, "fitting border must be retained")
  expect("single", constrained.config.border, "fitting native border")

  local rescued = tiny(1, 1, tiny_opts)
  expect(true, rescued.fits, "borderless 1x1 fit")
  expect(true, rescued.degraded_border, "1x1 border rescue")
  expect("none", rescued.border, "rescued border")
  expect("none", rescued.config.border, "rescued explicit native border")
  expect(1, rescued.inner_width, "rescued interior width")
  expect(1, rescued.inner_height, "rescued interior height")
  for _, size in ipairs({ { 0, 1 }, { 1, 0 } }) do
    local label = ("%dx%d float"):format(size[1], size[2])
    expect(false, tiny(size[1], size[2], tiny_opts).fits, label .. " bordered fit")
    expect(
      false,
      tiny(size[1], size[2], { border = "none", padding = 0 }).fits,
      label .. " borderless fit"
    )
    local split = style.split_opts({ avail_width = size[1], avail_height = size[2] }, {})
    expect(false, split.fits, label .. " split fit")
  end
  expect(before, editor_state(), "geometry preflight must preserve editor state")
  expect(windows, api.nvim_list_wins(), "geometry preflight must not create windows")
end

function cases.physical_minimum()
  local style = require("devon").style
  vim.o.cmdheight, vim.o.laststatus, vim.o.showtabline = 0, 0, 0
  local width, height = vim.o.columns, vim.o.lines
  for _, size in ipairs({ { 3, 3 }, { 1, 1 }, { 0, 1 }, { 1, 0 } }) do
    local cols, rows = unpack(size)
    local ok, err = pcall(function()
      vim.o.columns, vim.o.lines = cols, rows
    end)
    if ok then
      local opts = { border = "single", width = 1, height = 1, padding = 0 }
      local explicit =
        style.popup_opts(vim.tbl_extend("force", opts, { avail_width = cols, avail_height = rows }))
      expect({ cols, rows }, { vim.o.columns, vim.o.lines }, "accepted physical dimensions")
      expect(explicit, style.popup_opts(opts), "physical and explicit constraints match")
    else
      assert(tostring(err):match("E59[34]"), tostring(err))
    end
    vim.o.columns, vim.o.lines = width, height
    expect({ width, height }, { vim.o.columns, vim.o.lines }, "physical dimensions restored")
  end
end

function cases.popup_relative_border_roundtrip()
  local ui, testing = require("devon"), require("devon.testing")
  local host = api.nvim_get_current_win()
  local anchor = api.nvim_open_win(0, false, {
    relative = "editor",
    row = 5,
    col = 10,
    width = 3,
    height = 3,
    border = "none",
  })
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, { "X" })
  local popup = ui.popup({
    relative = "win",
    owner_win = anchor,
    enter = false,
    bufnr = buf,
    role = "code",
    width = 1,
    height = 1,
    border = "single",
  })
  local id = assert(popup:open())
  local border = assert(api.nvim_win_get_config(id).border)
  for _, size in ipairs({ 3, 1, 3 }) do
    api.nvim_win_set_config(anchor, { width = size, height = size })
    api.nvim_exec_autocmds("VimResized", { modeline = false })
    assert(
      vim.wait(1000, function()
        local cfg = api.nvim_win_get_config(id)
        if size == 1 then
          return cfg.border == "none"
        end
        return vim.deep_equal(border, cfg.border)
      end, 5),
      "border did not follow " .. size .. "x" .. size .. " anchor"
    )
    local cells = testing.grid({ cells = true }).cells
    expect("X", size == 1 and cells[6][11] or cells[7][12], "content stays inside the anchor")
    expect({ id, 1, 1, host }, {
      popup:winid(),
      api.nvim_win_get_width(id),
      api.nvim_win_get_height(id),
      api.nvim_get_current_win(),
    }, "same popup and focus")
  end
  popup:destroy()
  api.nvim_win_close(anchor, true)
  api.nvim_buf_delete(buf, { force = true })
end

function cases.popup_anchor_tabpage()
  local ui = require("devon")
  local tab, anchor = api.nvim_get_current_tabpage(), api.nvim_get_current_win()
  vim.cmd.tabnew()
  local other = api.nvim_get_current_tabpage()
  for _, relative in ipairs({ "win", "cursor" }) do
    local popup = ui.popup({ relative = relative, win = anchor, tabpage = other })
    local ok, err = pcall(popup.open, popup)
    assert(not ok and tostring(err):find("outside its tabpage", 1, true), tostring(err))
    popup:destroy()
  end
  local popup = ui.popup({ enter = false })
  local id = assert(popup:open())
  local ok, err = pcall(popup.update, popup, { tabpage = tab })
  assert(not ok and tostring(err):find("cannot retarget", 1, true), tostring(err))
  for _, relative in ipairs({ "win", "cursor" }) do
    ok, err = pcall(popup.update, popup, { relative = relative, win = anchor })
    assert(not ok and tostring(err):find("outside its tabpage", 1, true), tostring(err))
    expect(other, api.nvim_win_get_tabpage(id), "original float stays in its own tab")
  end
  popup:destroy()
end

local function expect_split_error(config, diagnostic)
  local ok, err = pcall(api.nvim_open_win, 0, false, config)
  assert(not ok, "native split unexpectedly opened for " .. vim.inspect(config))
  assert(tostring(err):find(diagnostic, 1, true), tostring(err))
end

function cases.split_preflight()
  local style = require("devon").style
  vim.o.equalalways = false
  vim.o.laststatus = 2
  local owner = api.nvim_get_current_win()
  expect(80, api.nvim_win_get_width(owner), "initial live window width")
  vim.o.winwidth = 40
  vim.o.winminwidth = 40
  local opts = { position = "right", width = 80 }
  expect(false, style.split_opts(opts).fits, "separator prevents two 40-column panes")
  expect_split_error({ split = "right", width = 40 }, "E36")

  vim.o.winminwidth = 39
  local side = style.split_opts(opts)
  expect(true, side.fits, "split fits when the sibling can use 39 columns")
  expect(40, side.inner_width, "split width clamped to preserve its sibling")
  local right = api.nvim_open_win(0, false, { split = side.position, width = side.width })
  expect(side.inner_width, api.nvim_win_get_width(right), "native right split width")
  expect(39, api.nvim_win_get_width(owner), "sibling width stays at its minimum")
  vim.o.winminwidth = 30
  for _, geometry in ipairs({ {}, { avail_height = 20 } }) do
    local top_level = vim.tbl_extend("force", { position = "right", win = -1 }, geometry)
    expect(false, style.split_opts(top_level).fits, "tab-wide split needs all three pane widths")
  end
  expect_split_error({ split = "right", win = -1, width = 30 }, "E36")
  api.nvim_win_close(right, true)

  vim.o.winminwidth = 1
  vim.o.winwidth = 1
  vim.o.winheight = 2
  vim.o.winminheight = 2
  for laststatus = 0, 3 do
    vim.o.laststatus = laststatus
    local height = api.nvim_win_get_height(owner)
    local stacked = style.split_opts({ position = "above", height = height })
    expect(true, stacked.fits, "stacked split fits under laststatus=" .. laststatus)
    local reserved_rows = laststatus == 1 and 2 or 1
    expect(height - reserved_rows - 2, stacked.inner_height, "stacked split clamped height")
    local above = api.nvim_open_win(0, false, { split = stacked.position, height = stacked.height })
    expect(stacked.inner_height, api.nvim_win_get_height(above), "native stacked split height")
    expect(2, api.nvim_win_get_height(owner), "sibling height stays at its minimum")
    api.nvim_win_close(above, true)
  end

  local narrow = api.nvim_open_win(0, true, { split = "right", width = 18 })
  expect(18, api.nvim_win_get_width(narrow), "narrow live window width")
  local below = style.split_opts({ position = "below" })
  expect(true, below.fits, "split fits in the narrow current pane")
  expect(18, below.inner_width, "unanchored split uses the current pane width")
  local child = api.nvim_open_win(0, false, { split = below.position, height = below.height })
  expect(below.inner_width, api.nvim_win_get_width(child), "native unanchored split width")
  expect(below.inner_height, api.nvim_win_get_height(child), "native unanchored split height")

  local anchored = style.split_opts({ win = owner })
  expect(api.nvim_win_get_width(owner), anchored.inner_width, "explicit split target width")
  expect(anchored, style.split_opts({ anchor = owner }), "anchor selects the same window")
  local injected = style.split_opts({ win = owner, avail_width = 9, avail_height = 5, height = 99 })
  expect(
    { true, 9, 2 },
    { injected.fits, injected.inner_width, injected.inner_height },
    "injected rectangle"
  )
end

function cases.split_preflight_top_level_winbar()
  local style = require("devon").style
  vim.o.equalalways = false
  vim.o.cmdheight, vim.o.laststatus = 1, 2
  vim.o.winheight = 10
  vim.o.winminheight = 10
  local owner = api.nvim_get_current_win()
  expect(22, api.nvim_win_get_height(owner), "live edit area at 24 lines")
  vim.wo[owner].winbar = "Current pane"
  for _, position in ipairs({ "above", "below" }) do
    for _, geometry in ipairs({ {}, { avail_width = 80 }, { avail_height = 22 } }) do
      local opts = vim.tbl_extend("force", { position = position, win = -1, height = 10 }, geometry)
      expect(
        false,
        style.split_opts(opts).fits,
        "both window bars count in a top-level " .. position
      )
    end
    expect_split_error({ split = position, win = -1, height = 10 }, "E36")
  end

  vim.o.winminheight = 9
  local result = style.split_opts({ position = "below", win = -1, height = 9, avail_height = 22 })
  expect(true, result.fits, "tab-wide split fits with one less row of minimum height")
  expect(10, result.height, "new pane includes its inherited window bar")
  local child =
    api.nvim_open_win(0, false, { split = result.position, win = -1, height = result.height })
  expect(result.inner_height, api.nvim_win_get_height(child), "native top-level split height")
  expect("Current pane", vim.wo[child].winbar, "native top-level split copies the current winbar")
end

local function open_float()
  return api.nvim_open_win(0, true, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 8,
    height = 3,
    border = "none",
  })
end

function cases.split_preflight_float_target()
  local style = require("devon").style
  vim.o.equalalways = false
  vim.o.winwidth = 12
  vim.o.winminwidth = 12
  local owner = api.nvim_get_current_win()
  local narrow = api.nvim_open_win(0, false, { split = "right", width = 18 })
  expect(61, api.nvim_win_get_width(owner), "wide previous window")
  expect(18, api.nvim_win_get_width(narrow), "narrow last ordinary window")

  local function check_stacked_split(target, opts)
    local target_width = api.nvim_win_get_width(target)
    local target_height = api.nvim_win_get_height(target)
    local target_pos = api.nvim_win_get_position(target)
    local result = style.split_opts(opts)
    expect(true, result.fits, "an implicit split uses the last ordinary window")
    expect(nil, result.win, "resolved target does not add a result field")
    local config = { split = result.position, win = opts.win, height = math.max(1, result.height) }
    local child = api.nvim_open_win(0, false, config)
    expect(target_width, result.inner_width, "preflight uses the last ordinary pane width")
    expect(target_width, api.nvim_win_get_width(child), "native split uses the same width")
    expect(
      target_height - 1 - vim.o.winminheight,
      result.height,
      "preflight clamps to target height"
    )
    expect(
      result.inner_height,
      api.nvim_win_get_height(child),
      "native split uses the clamped height"
    )
    expect(target_pos, api.nvim_win_get_position(child), "native split is above the target pane")
    api.nvim_win_close(child, true)
  end

  local float = open_float()
  expect(owner, fn.win_getid(fn.winnr("#")), "previous window is the wider pane")
  expect(false, style.split_opts({ position = "right" }).fits, "narrow target would raise E36")
  expect_split_error({ split = "right", width = 12 }, "E36")
  check_stacked_split(narrow, { position = "above", height = 99 })
  expect(false, style.split_opts({ win = float }).fits, "explicit floating target cannot be split")
  expect_split_error({ split = "above", win = float, height = 2 }, "Cannot split a floating window")
  api.nvim_win_close(float, true)

  local nested = api.nvim_open_win(0, false, { win = narrow, split = "below", height = 7 })
  api.nvim_set_current_win(owner)
  open_float()
  open_float()
  for _, geometry in ipairs({ {}, { avail_width = 18 } }) do
    local opts = vim.tbl_extend("force", { position = "above", win = 0, height = 99 }, geometry)
    check_stacked_split(nested, opts)
  end
end

function cases.split_preflight_equalalways()
  local style = require("devon").style
  vim.o.equalalways = false
  vim.o.winwidth = 10
  vim.o.winminwidth = 10
  local owner = api.nvim_get_current_win()
  local narrow = api.nvim_open_win(0, false, { split = "right", width = 15 })

  local function check_redistribution(target)
    for _, direction in ipairs({ "both", "hor", "ver" }) do
      for _, enabled in ipairs({ false, true }) do
        vim.o.eadirection, vim.o.equalalways = direction, enabled
        if api.nvim_win_resize then
          api.nvim_win_resize(target, 15, -1, {})
        else
          api.nvim_win_set_width(target, 15)
        end
        expect(15, api.nvim_win_get_width(target), "narrow split target")
        local result = style.split_opts({ win = target, position = "right", width = 10 })
        expect(enabled, result.fits, "equalalways controls redistributable width for " .. direction)
        local config = { win = target, split = result.position, width = 10 }
        if enabled then
          expect(10, result.width, "preflight can request the minimum width")
          local child = api.nvim_open_win(0, false, config)
          assert(api.nvim_win_get_width(child) >= result.width, "native split has room")
          api.nvim_win_close(child, true)
        else
          expect_split_error(config, "E36")
        end
      end
    end
  end

  check_redistribution(narrow)
  expect(
    false,
    style.split_opts({ win = narrow, position = "right", avail_width = 15 }).fits,
    "an injected split-axis size sets the entire width budget"
  )
  vim.o.equalalways = false
  local nested = api.nvim_open_win(0, false, { win = narrow, split = "below", height = 7 })
  check_redistribution(nested)
  expect(owner, api.nvim_get_current_win(), "background splits preserve focus")
end

function cases.capability_controls()
  local ui = require("devon")
  local before = editor_state()
  local features = vim.deepcopy(ui.features)
  console.check_queries(ui, console.PUBLIC_LEVEL)
  for _, level in ipairs({ 1, 2 }) do
    console.check_queries(console.control(level), level)
  end
  for _, missing in ipairs(console.additions) do
    local control = console.control(2, missing)
    local ok, why = control.require({ api = 2, features = console.additions })
    assert(not ok and why:find(missing, 1, true) and not control.has(missing))
  end
  expect(features, ui.features, "controls never alter the live capability table")
  expect(before, editor_state(), "queries leave editor intact")
  assert_loaded_modules("isolated capability controls")
end

function cases.public_surface()
  local ui = require("devon")
  console.check_queries(ui, console.PUBLIC_LEVEL)
  assert(type(ui.preview.follow) == "function" and type(ui.kv.format) == "function")
  local tree = ui.tree.new()
  local rows = ui.table.new({ columns = { { id = "a", title = "A" } } })
  assert(tree.update_node)
  for _, widget in ipairs({ tree, rows }) do
    local source = widget:selection_source()
    assert(source.id_at and source.item_at and source.observe and source.snapshot)
    local off = source.observe(function() end)
    off()
    off()
    widget:destroy()
  end
  local log = ui.log.new()
  assert(log.pause and log.resume)
  log:destroy()
  local layout = ui.layout.new({ panes = { { name = "a" }, { name = "b" }, { name = "c" } } })
  assert(layout.toggle_zoom)
  layout:destroy()
  assert(not pcall(ui.layout.new, { root = false }))
  for _, sink in ipairs({ "native", false }) do
    ui.setup({ progress_sink = sink })
  end
  assert(not pcall(ui.setup, { progress_sink = "invalid" }))
end

function cases.kv_purity()
  local ui = require("devon")
  local text = require("devon.text")
  local format = ui.kv.format
  local items = {
    {
      label = "额度",
      value = { { "8/10", { "DevonOk", "DevonAccent" } } },
      badge = {
        text = "[est]",
      },
    },
  }
  local opts = { indent = 2, width = 17 }
  local inputs = vim.deepcopy({ items, opts })
  local function state()
    local handles = {}
    vim.uv.walk(function(handle)
      handles[handle] = true
    end)
    return {
      editor = editor_state(),
      handles = handles,
      windows = api.nvim_list_wins(),
      buffers = api.nvim_list_bufs(),
      current = api.nvim_get_current_win(),
      tick = api.nvim_buf_get_changedtick(0),
      cellwidths = fn.getcellwidths(),
      ambiwidth = vim.o.ambiwidth,
      timers = fn.timer_info(),
      autocmds = api.nvim_get_autocmds({}),
    }
  end
  local before = state()
  assert_loaded_modules("before kv", text)
  local intercepted = {}
  for target, names in pairs({
    [vim.uv] = { "new_timer", "fs_open", "spawn", "new_tcp" },
    [io] = { "open", "popen", "write" },
    [vim] = { "system", "defer_fn", "schedule" },
    [fn] = { "readfile", "writefile", "timer_start", "system" },
    [api] = { "nvim_win_get_width", "nvim_set_hl", "nvim_create_autocmd", "nvim_set_option_value" },
  }) do
    for _, name in ipairs(names) do
      intercepted[#intercepted + 1] = { target, name, target[name] }
      target[name] = function()
        error("unexpected formatter call " .. name)
      end
    end
  end
  local ok, err = xpcall(function()
    local first = format(items, opts)
    for _ = 1, 8 do
      expect(first, format(items, opts), "repeatable summary")
    end
    format(items)
  end, debug.traceback)
  for _, entry in ipairs(intercepted) do
    entry[1][entry[2]] = entry[3]
  end
  assert(ok, err)
  expect(inputs, { items, opts }, "formatter inputs")
  expect(before, state(), "formatter editor state")
  assert_loaded_modules("after kv", text)
end

if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
  assert(cases[arg[1]], "unknown contract case " .. arg[1])()
  return
end

local script = fn.fnamemodify(arg[0], ":p")
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "--noplugin",
      "-l",
      script,
      name,
      vim.o.runtimepath,
    }, { text = true, timeout = 10000 })
    :wait()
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
