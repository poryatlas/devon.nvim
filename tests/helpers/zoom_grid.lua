local zoom = dofile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/zoom.lua")
local function check(mode)
  local form = zoom.new(mode)
  assert(form:open())
  local function visible(label)
    local screen = table.concat(require("devon.testing").grid().lines, "\n")
    assert(screen:find(label, 1, true), mode .. " " .. label .. " " .. screen)
  end
  visible("Routes")
  if form:orientation() == "single" then
    for i, title in ipairs({ "Detail", "Log", "Routes" }) do
      assert(form:cycle_pane())
      visible(title .. " " .. (i % 3 + 1) .. "/3")
    end
  else
    visible("Detail")
    visible("Log")
  end
  assert(form:toggle_zoom("detail"))
  visible("Detail 2/3")
  assert(form:toggle_zoom("log"))
  visible("Log 3/3")
  assert(form:toggle_zoom("log"))
  visible("Routes")
  form:destroy()
end

return function(cases)
  function cases.zoom_screen()
    local testing = require("devon.testing")
    for _, size in ipairs({
      { 40, 12 },
      { 60, 20 },
      { 80, 24 },
      { 70, 55 },
      { 120, 40 },
      { 220, 65 },
      {
        320,
        80,
      },
    }) do
      testing.with_size(size[1], size[2], function()
        check("float")
      end)
    end
    -- A headless split grid has the original host frame. Use the attached
    -- driver for physical split resizes and the headless default here.
    check("split")
  end
end
