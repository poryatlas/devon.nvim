return function(_, report, checked, pass, case)
  local review = dofile("tests/helpers/review.lua")
  local api = vim.api
  local s = review.start()
  local h = s.h
  local function position()
    local w = h.detail:winid()
    assert(api.nvim_get_current_win() == h.winid and api.nvim_win_get_height(w) == 10)
    return vim.fn.getwininfo(w)[1]
  end
  local function bind(key, fn)
    vim.keymap.set(
      "n",
      key,
      checked(function()
        fn()
        report("step")
      end),
      { buffer = h.bufnr }
    )
  end
  assert(position().topline == 1 and h.choice == "cancel")
  bind("V", function()
    local pos = position()
    assert(pos.botline == 100 and pos.topline > 1, vim.inspect(pos))
  end)
  bind("W", function()
    assert(position().topline == 1 and h.choice == "confirm")
    h:update({ message = "Updated wording" })
    assert(h.choice == "cancel")
  end)
  bind("R", function()
    assert(h.choice == "confirm")
    local token = h:mark_stale("Changed")
    h:update({ preview = review.spec("new"), enabled = true }, token)
    assert(h.choice == "cancel" and position().topline == 1)
  end)
  h:on("close", function()
    vim.schedule(checked(function()
      review.check(s, case.approve and "initial" or nil)
      assert(api.nvim_get_current_win() == s.owner)
      report("step")
      pass()
    end))
  end)
  report("ready")
end
