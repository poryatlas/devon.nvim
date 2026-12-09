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

return M
