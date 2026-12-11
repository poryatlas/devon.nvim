local M = {}
-- A relative runtimepath gives this chunk a relative source name.
local source = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(source, ":p:h:h:h")

function M.check()
  local devon = require("devon")
  local theme = require("devon.theme")
  local health = vim.health
  health.start("Devon UI kernel")
  local version = vim.version()
  local supported = vim.fn.has("nvim-0.11.0") == 1
  local report_version = supported and health.ok or health.error
  report_version(("Neovim %s (minimum 0.11.0)"):format(tostring(version)))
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
    health.info(name .. ": " .. (opts[name] and "configured" or "default"))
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
