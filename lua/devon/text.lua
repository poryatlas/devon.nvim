local M = {}

local default_truncate = ">"

---@param str string
---@param opts? { keep_tabs?: boolean }
---@return string
function M.normalize(str, opts)
  assert(type(str) == "string", "expected text to be a string")
  str = str:gsub("\r\n", " ")
  if opts and opts.keep_tabs then
    str = str:gsub("[%z\1-\8\10-\31\127]", " ")
  else
    str = str:gsub("[%z\1-\31\127]", " ")
  end
  -- Match C1 controls by their UTF-8 encoding to preserve other multibyte characters.
  return (str:gsub("\194[\128-\159]", " "))
end

---@param str string
---@return string
local function sanitize_line_breaks(str)
  assert(type(str) == "string", "expected text to be a string")
  return (str:gsub("\r\n", " "):gsub("[%z\r\n]", " "))
end

---@param str string
---@return integer
function M.display_width(str)
  return vim.fn.strdisplaywidth(str)
end

---@param fragment DevonFragment
---@return string
local function fragment_text(fragment)
  if type(fragment) == "string" then
    return fragment
  end
  return fragment[1]
end

---@param fragments DevonFragment[]
---@param normalize_full boolean
---@param normalize_opts? { keep_tabs?: boolean }
---@return string[]
local function normalize_fragment_parts(fragments, normalize_full, normalize_opts)
  local parts = {}
  local prev_ended_cr = false

  for i, fragment in ipairs(fragments) do
    local raw = fragment_text(fragment)
    assert(type(raw) == "string", "expected text to be a string")
    if prev_ended_cr and raw:sub(1, 1) == "\n" then
      raw = raw:sub(2)
      prev_ended_cr = false
    end
    if #raw > 0 then
      prev_ended_cr = raw:sub(-1) == "\r"
    end
    if normalize_full then
      parts[i] = M.normalize(raw, normalize_opts)
    else
      parts[i] = sanitize_line_breaks(raw)
    end
  end

  return parts
end

---@param fragments DevonFragment[]
---@param opts? { normalize?: boolean, keep_tabs?: boolean, id?: string, depth?: integer, meta?: table }
---@return DevonLine
function M.compile(fragments, opts)
  opts = opts or {}
  local parts = normalize_fragment_parts(fragments, opts.normalize ~= false, opts)
  local spans = {}
  local start_byte = 0

  for i, fragment in ipairs(fragments) do
    local str = parts[i]
    local end_byte = start_byte + #str
    if end_byte > start_byte and type(fragment) == "table" and fragment[2] ~= nil then
      spans[#spans + 1] = { start_byte, end_byte, hl = fragment[2], priority = fragment.priority }
    end
    start_byte = end_byte
  end

  return {
    text = table.concat(parts),
    spans = spans,
    id = opts.id,
    depth = opts.depth,
    meta = opts.meta,
  }
end

local function prefix_bytes(str, truncate, width, truncate_width)
  local low, high = 0, vim.fn.strcharlen(str)
  local bytes = 0
  local budget = width - truncate_width

  -- Slice graphemes across fragment boundaries, then check the actual joined width.
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    local prefix = vim.fn.strcharpart(str, 0, middle, true)
    if M.display_width(prefix) <= budget and M.display_width(prefix .. truncate) <= width then
      low = middle
      bytes = #prefix
    else
      high = middle - 1
    end
  end
  return bytes
end

---@param fragment DevonFragment
---@param str string
---@return DevonFragment
local function with_text(fragment, str)
  if type(fragment) == "string" then
    return str
  end
  local copy = {}
  for key, value in pairs(fragment) do
    copy[key] = value
  end
  copy[1] = str
  return copy
end

---@param fragments DevonFragment[]
---@param width integer
---@param opts? { truncate?: string, icons?: { truncate?: string }, truncate_hl?: DevonHl }
---@return DevonFragment[]
function M.fit(fragments, width, opts)
  if width < 1 then
    return {}
  end
  opts = opts or {}

  local parts = normalize_fragment_parts(fragments, true)

  local str = table.concat(parts)
  local remaining = #str
  local truncate
  if M.display_width(str) > width then
    local icon = opts.truncate or (opts.icons and opts.icons.truncate) or default_truncate
    truncate = M.normalize(icon)
    local truncate_width = M.display_width(truncate)
    if truncate_width > width then
      truncate = default_truncate
      truncate_width = M.display_width(truncate)
    end

    remaining = 0
    if width > truncate_width then
      remaining = prefix_bytes(str, truncate, width, truncate_width)
    end
  end

  local fitted = {}
  for i, part in ipairs(parts) do
    if truncate and remaining == 0 then
      break
    end
    local kept = part:sub(1, remaining)
    fitted[i] = with_text(fragments[i], kept)
    remaining = remaining - #kept
  end

  if truncate and truncate ~= "" then
    local hl = opts.truncate_hl
    fitted[#fitted + 1] = hl and { truncate, hl } or truncate
  end
  return fitted
end

local function is_continuation(byte)
  return byte ~= nil and byte >= 0x80 and byte <= 0xBF
end

local function is_boundary(str, offset)
  return not is_continuation(str:byte(offset + 1))
end

local function valid_utf8(str)
  local i = 1
  while i <= #str do
    local a, b, c, d = str:byte(i, i + 3)
    if a < 0x80 then
      i = i + 1
    elseif a >= 0xC2 and a <= 0xDF and is_continuation(b) then
      i = i + 2
    elseif
      a >= 0xE0
      and a <= 0xEF
      and is_continuation(b)
      and is_continuation(c)
      and not (a == 0xE0 and b < 0xA0 or a == 0xED and b >= 0xA0)
    then
      i = i + 3
    elseif
      a >= 0xF0
      and a <= 0xF4
      and is_continuation(b)
      and is_continuation(c)
      and is_continuation(d)
      and not (a == 0xF0 and b < 0x90 or a == 0xF4 and b > 0x8F)
    then
      i = i + 4
    else
      return false
    end
  end
  return true
end

local function check_highlight_name(name)
  assert(
    type(name) == "string" and #name <= 200 and name:match("^[A-Za-z0-9_.@-]+$"),
    "invalid render highlight group name"
  )
end

local function check_highlight(hl)
  if type(hl) == "string" then
    check_highlight_name(hl)
    return
  end
  assert(vim.islist(hl) and #hl > 0, "span highlight must be a string or a non-empty list")
  for _, group in ipairs(hl) do
    check_highlight_name(group)
  end
end

local function check_priority(priority)
  assert(
    priority == nil
      or (type(priority) == "number" and priority % 1 == 0 and priority >= 0 and priority <= 0xFFFF),
    "render span priority must be an integer between 0 and 65535"
  )
end

M._check_priority = check_priority
M._check_highlight = check_highlight
M._valid_utf8 = valid_utf8
M._is_boundary = is_boundary

local badges = {
  ["[stale]"] = { "S", "DevonStale" },
  ["[unknown]"] = { "?", "DevonUnknown" },
  ["[est]"] = { "E", "DevonEstimated" },
}

local function kv_line(item, width, indent)
  vim.validate("summary item", item, "table")
  vim.validate("summary label", item.label, "string")
  local body = { item.label, ": " }
  if type(item.value) == "string" then
    body[#body + 1] = item.value
  else
    assert(vim.islist(item.value), "summary value must be a string or fragment list")
    vim.list_extend(body, item.value)
  end

  -- Validate before clipping so even omitted fragments obey DevonDoc boundaries.
  for _, fragment in ipairs(body) do
    local value = fragment_text(fragment)
    assert(type(value) == "string" and valid_utf8(value), "invalid summary text")
    if type(fragment) == "table" and fragment[2] ~= nil then
      check_highlight(fragment[2])
      check_priority(fragment.priority)
    end
  end
  local natural = M.display_width(table.concat(normalize_fragment_parts(body, true)))
  local badge, remaining = item.badge, width
  local token
  if badge ~= nil then
    vim.validate("summary badge", badge, "table")
    assert(type(badge.text) == "string" and valid_utf8(badge.text), "invalid summary badge text")
    local name = M.normalize(badge.text)
    assert(name:find("%S"), "summary badge must contain visible text")
    if badge.hl ~= nil then
      check_highlight(badge.hl)
    end
    local builtin = badges[name]
    local hl = badge.hl or (builtin and builtin[2]) or "DevonInfo"
    local cells = M.display_width(name)
    if cells > width then
      -- A clipped prefix could stand for several different states.
      if width == 0 then
        return M.compile({})
      end
      return M.compile({ { builtin and builtin[1] or default_truncate, hl } })
    end
    token = { name, hl }
    remaining = width - cells
    if remaining < 2 then
      return M.compile({ token })
    end
    remaining = remaining - 1
  end

  -- Sacrifice indentation before clipping a readable body.
  indent = math.min(indent, math.max(0, remaining - natural))
  local fragments = natural > remaining and M.fit(body, remaining) or body
  if indent > 0 then
    table.insert(fragments, 1, string.rep(" ", indent))
  end
  if token then
    fragments[#fragments + 1] = " "
    fragments[#fragments + 1] = token
  end
  return M.compile(fragments)
end

---@param items DevonKvItem[]
---@param opts? {width?: integer, indent?: integer}
---@return DevonDoc
function M._format_kv(items, opts)
  assert(vim.islist(items), "summary items must be a list")
  vim.validate("summary options", opts, "table", true)
  opts = opts or {}
  for _, key in ipairs({ "width", "indent" }) do
    local value = opts[key]
    assert(
      value == nil or (type(value) == "number" and value >= 0 and value % 1 == 0),
      "summary " .. key .. " must be a nonnegative integer"
    )
  end
  local lines = {}
  for i, item in ipairs(items) do
    lines[i] = kv_line(item, opts.width or math.huge, opts.indent or 0)
    for _, span in ipairs(lines[i].spans) do
      if type(span.hl) == "table" then
        span.hl = vim.list_extend({}, span.hl)
      end
    end
  end
  return { lines = lines }
end

return M
