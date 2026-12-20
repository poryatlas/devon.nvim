local M = {}
-- A relative runtimepath gives this chunk a relative source name.
local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p:h:h:h")

local samples = { "0.12.0", "0.12.7", "0.13.0" }
local stage_a = "316cf0793f2a32bcbb6b05014eefa8dcf56a957f"

local function component(n)
  return type(n) == "number" and n >= 0 and n % 1 == 0
end

-- Describe the installed revision. A matrix entry alone says nothing about
-- the results of an individual checkout or the timing of a support change.
local function report_version(health, v)
  local known = type(v) == "table"
    and component(v.major)
    and component(v.minor)
    and component(v.patch)
    and (v.prerelease == nil or (type(v.prerelease) == "string" and v.prerelease ~= ""))
  local release = known and not v.prerelease
  local below = known
    and v.major == 0
    and (v.minor < 12 or (v.minor == 12 and v.patch == 0 and not release))
  local display = known and tostring(v) or "unknown"
  local minimum = not known and health.warn or below and health.error or health.ok
  minimum(("Neovim %s (minimum 0.12.0)"):format(display))
  health.info("Target lines: 0.12.x, 0.13.x")
  health.info("Qualification samples: " .. table.concat(samples, ", "))
  local report, detail
  local tuple = known and ("%d.%d.%d"):format(v.major, v.minor, v.patch)
  if not known then
    report, detail = health.warn, "Unknown build, cannot verify minimum"
  elseif below then
    report, detail = health.error, "Below minimum, upgrade to Neovim 0.12.0 or later"
  elseif not release then
    report, detail =
      health.warn, v.prerelease:match("^dev") and "Development build" or "Pre-release build"
  elseif v.major == 0 and (v.minor == 12 or v.minor == 13) then
    report, detail = health.ok, "Within target lines"
  else
    report, detail = health.warn, "Outside target lines"
  end
  local fixed = release and vim.tbl_contains(samples, tuple)
  report(detail .. ", fixed sample: " .. (fixed and "yes" or "no"))
  if below and release and v.minor == 11 then
    health.info("To stay on Neovim 0.11, pin stage A at " .. stage_a)
  end
  health.info("See the delivery record for the tested revision and results.")
end

function M.check()
  local devon = require("devon")
  local theme = require("devon.theme")
  local health = vim.health
  health.start("Devon UI kernel")
  report_version(health, vim.version())
  health.ok("Runtime dependencies: native Neovim and Lua")
  if vim.fn.isdirectory(root .. "/plugin") == 1 then
    health.error("Unexpected plugin/ directory under " .. root)
  else
    health.ok("Devon has no plugin/ directory")
  end
  for _, name in ipairs({ "winborder", "mouse", "clipboard", "termguicolors", "ambiwidth" }) do
    health.info(name .. " = " .. vim.inspect(vim.o[name]))
  end
  health.info("Custom cell width ranges: " .. #vim.fn.getcellwidths())
  health.info("api_level = " .. devon.api_level)
  for _, name in ipairs({ "stable", "experimental" }) do
    local keys = vim.tbl_keys(devon.features[name])
    table.sort(keys)
    health.info(("%s (%d): %s"):format(name, #keys, table.concat(keys, ", ")))
  end
  local opts = devon.setup_opts
  health.info("Host setup called: " .. tostring(devon._setup_called == true))
  health.info(
    ("border=%s help_key=%s icons=%s"):format(
      vim.inspect(opts.border),
      vim.inspect(opts.help_key),
      vim.inspect(opts.icons)
    )
  )
  for _, name in ipairs({ "notify_sink", "progress_sink", "on_status_change" }) do
    local mode = opts[name] == "native" and "native" or (opts[name] and "configured" or "default")
    health.info(name .. ": " .. mode)
  end
  for _, d in ipairs(theme.diagnostics()) do
    if d.source == "highlights" then
      health.warn(d.kind .. ": " .. d.message)
    end
  end
  -- Measure the host preset and live icon sources using current terminal widths.
  for _, d in ipairs(theme._inspect_active_icons()) do
    health.warn(d.kind .. ": " .. d.message)
  end
end

return M
