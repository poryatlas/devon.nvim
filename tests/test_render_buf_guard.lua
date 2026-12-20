local api, fn = vim.api, vim.fn
local devon, buf, render, guard
local cases = {}

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function expect_error(label, work, reason)
  local ok, err = pcall(work)
  assert(not ok, label .. " must fail")
  if reason then
    assert(tostring(err):find(reason, 1, true), label .. " raised " .. tostring(err))
  end
end

local function with_replacement(target, key, wrap, work)
  local original = target[key]
  target[key] = wrap(original)
  local ok, result = xpcall(work, debug.traceback)
  target[key] = original
  if not ok then
    error(result, 0)
  end
  return result
end

local function lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function extmarks(bufnr, ns)
  return api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
end

local function caller_buffer(contents)
  local bufnr = api.nvim_create_buf(false, false)
  if contents then
    api.nvim_buf_set_lines(bufnr, 0, -1, true, contents)
  end
  return bufnr
end

local function one_line(text, group)
  return { lines = { { text = text, spans = { { 0, #text, hl = group or "DevonOk" } } } } }
end

local function editor_state()
  return {
    highlights = api.nvim_get_hl(0, { link = true }),
    autocmds = api.nvim_get_autocmds({}),
  }
end

local function buffer_state(bufnr)
  local bo = vim.bo[bufnr]
  return {
    lines = lines(bufnr),
    tick = api.nvim_buf_get_changedtick(bufnr),
    extmarks = extmarks(bufnr, -1),
    mark = api.nvim_buf_get_mark(bufnr, "a"),
    name = api.nvim_buf_get_name(bufnr),
    modifiable = bo.modifiable,
    modified = bo.modified,
    buftype = bo.buftype,
    bufhidden = bo.bufhidden,
    swapfile = bo.swapfile,
    undolevels = bo.undolevels,
    filetype = bo.filetype,
    role = vim.b[bufnr].devon_role,
    client = vim.b[bufnr].devon_client,
  }
end

local function watch_modifiable()
  local changes = {}
  local id = api.nvim_create_autocmd("OptionSet", {
    pattern = "modifiable",
    callback = function()
      changes[#changes + 1] = vim.v.option_new
    end,
  })
  return changes, id
end

local function expect_pristine_refusal(bufnr, label, work, reason)
  local changes, observer = watch_modifiable()
  expect({}, fn.getcompletion("Devon", "highlight"), label .. " starts with zero Devon highlights")
  local before_editor, before_buffer = editor_state(), buffer_state(bufnr)
  expect_error(label, work, reason)
  expect(before_buffer, buffer_state(bufnr), label .. " preserves the buffer")
  expect({}, changes, label .. " never toggles modifiable")
  expect(before_editor, editor_state(), label .. " adds zero highlights and autocmds")
  api.nvim_del_autocmd(observer)
end

function cases.borrowed_identical_and_decor_detach()
  local bufnr = caller_buffer({ "unchanged" })
  local ns, decor_ns = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  api.nvim_buf_set_extmark(bufnr, ns, 0, 0, { end_col = 9, hl_group = "Search" })
  local doc = one_line("unchanged", "Search")
  local function apply()
    render.apply(bufnr, ns, doc)
  end

  local borrower = buf.attach(bufnr, "borrowed_readonly", { role = "code" })
  expect_pristine_refusal(bufnr, "borrowed buffer with identical text and span", apply)

  local decoration = buf.attach_decor(bufnr, decor_ns)
  buf.detach(bufnr, decoration)
  local rec = assert(buf.record(bufnr))
  expect("borrowed_readonly", rec.mode, "detaching decoration retains borrowed mode")
  expect({ [borrower] = true }, rec.borrow_tokens, "detaching decoration retains the borrower")
  expect({}, rec.decor_ns, "detaching the sole decoration removes its namespace grant")
  expect(true, vim.bo[bufnr].modifiable, "borrowed fixture is writable to its caller")
  expect_pristine_refusal(bufnr, "borrowed buffer after decoration detach", apply)

  local before = buffer_state(bufnr)
  buf.destroy(bufnr)
  assert(api.nvim_buf_is_valid(bufnr), "destroy must preserve a borrowed buffer")
  expect(before, buffer_state(bufnr), "destroy preserves borrowed content and options")
end

function cases.borrowed_cached_noop_is_denied()
  local bufnr, ns = caller_buffer(), api.nvim_create_namespace("")
  local doc = one_line("cached")
  render.apply(bufnr, ns, doc)
  buf.attach(bufnr, "borrowed_readonly", { role = "code" })
  local before = buffer_state(bufnr)
  expect_error("borrowed buffer with a cached identical doc", function()
    render.apply(bufnr, ns, doc)
  end)
  expect(before, buffer_state(bufnr), "cached borrowed denial preserves the buffer")
end

local function expect_unregistered_write(bufnr, ns)
  expect(nil, buf.record(bufnr), "writable caller has no registration")
  local changes, observer = watch_modifiable()
  expect(1, render.apply(bufnr, ns, one_line("updated")).writes, "unregistered text write")
  expect({ "updated" }, lines(bufnr), "unregistered rendered text")
  expect("DevonOk", extmarks(bufnr, ns)[1][4].hl_group, "unregistered highlight")
  expect(true, vim.bo[bufnr].modifiable, "unregistered caller stays writable")
  expect({}, changes, "unregistered write never toggles modifiable")
  api.nvim_del_autocmd(observer)
end

local function reverse_detach(mode)
  local bufnr = caller_buffer({ "caller" })
  local ns, decor_ns = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  local grant = buf.attach(bufnr, mode, { ns = ns, role = "test", client = "owner" })
  local decoration = buf.attach_decor(bufnr, decor_ns)

  buf.detach(bufnr, grant)
  local rec = assert(buf.record(bufnr), "the decoration keeps the caller registered")
  expect(nil, rec.mode, mode .. " loses its mode when the last non-decoration grant detaches")
  expect({
    owned = false,
    borrow_tokens = {},
    decor_ns = { [decor_ns] = { [decoration] = true } },
  }, rec, mode .. " becomes decoration-only")
  expect_pristine_refusal(bufnr, mode .. " after final text or borrow grant detaches", function()
    render.apply(bufnr, ns, one_line("caller"))
  end)

  buf.detach(bufnr, decoration)
  expect_unregistered_write(bufnr, ns)
end

function cases.borrower_detaches_before_decoration()
  reverse_detach("borrowed_readonly")
end

function cases.lent_writer_detaches_before_decoration()
  reverse_detach("lent_display")
end

function cases.caller_cannot_claim_owned_mode()
  local bufnr, ns = caller_buffer({ "caller" }), api.nvim_create_namespace("")
  vim.bo[bufnr].filetype = "lua"
  vim.b[bufnr].devon_role = "caller"
  vim.b[bufnr].devon_client = "caller"
  api.nvim_buf_set_mark(bufnr, "a", 1, 2, {})
  api.nvim_buf_set_extmark(bufnr, ns, 0, 2, { end_col = 4, hl_group = "Search" })

  for _, mode in ipairs({ "owned_display", "owned_editable" }) do
    expect_pristine_refusal(bufnr, "caller claiming " .. mode, function()
      buf.attach(bufnr, mode, { ns = ns, role = "detail", client = "test" })
    end)
    expect(nil, buf.record(bufnr), "rejected " .. mode .. " leaves no record")
  end
end

function cases.decoration_only_then_unregistered()
  local bufnr = caller_buffer({ "caller" })
  local ns, decor_ns = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  local decoration = buf.attach_decor(bufnr, decor_ns)
  expect_pristine_refusal(bufnr, "decoration-only buffer", function()
    render.apply(bufnr, decor_ns, one_line("updated"))
  end)
  local before = buffer_state(bufnr)
  buf.destroy(bufnr)
  assert(api.nvim_buf_is_valid(bufnr), "destroy must preserve a decoration-only buffer")
  expect(before, buffer_state(bufnr), "destroy preserves a decoration-only caller")

  buf.detach(bufnr, decoration)
  expect_unregistered_write(bufnr, ns)
end

local function scratch_lifecycle(mode)
  local editable = mode == "owned_editable"
  local bufnr = buf.create_scratch({
    attachment = mode,
    modifiable = editable,
    role = "test",
    client = "owner",
    filetype = "devon_test",
  })
  local ns, decor_ns = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  local bo = vim.bo[bufnr]
  expect("nofile", bo.buftype, "owned scratch buftype")
  expect("hide", bo.bufhidden, "owned scratch lifetime on hide")
  expect(false, bo.swapfile, "owned scratch has no swapfile")
  expect("devon_test", bo.filetype, "owned scratch filetype")
  expect("test", vim.b[bufnr].devon_role, "owned scratch role")
  expect("owner", vim.b[bufnr].devon_client, "owned scratch client")
  assert(api.nvim_buf_get_name(bufnr):match("^devon://test#%d+$"), "owned scratch name")
  expect(editable, bo.modifiable, "initial scratch lock")

  local function expect_unclaimed()
    local rec = assert(buf.record(bufnr), "unclaimed owned scratch retains its record")
    expect(true, rec.owned, "owned scratch lifetime")
    expect(mode, rec.mode, "owned scratch retains its mode")
    expect(nil, rec.text_writer, "owned scratch has no text writer")
    expect(nil, rec.writer_token, "owned scratch has no writer grant")
    expect({}, rec.decor_ns, "owned scratch needs no decoration grant to stay registered")
  end

  local doc = one_line("first claim")
  expect_unclaimed()
  expect_pristine_refusal(bufnr, "unclaimed " .. mode, function()
    render.apply(bufnr, ns, doc)
  end)

  local writer = buf.attach(bufnr, mode, { ns = ns })
  local decoration = buf.attach_decor(bufnr, decor_ns)
  expect_pristine_refusal(bufnr, mode .. " denies decoration writer", function()
    render.apply(bufnr, decor_ns, doc)
  end)
  expect(1, render.apply(bufnr, ns, doc).writes, "owned writer may render")
  expect({ "first claim" }, lines(bufnr), "owned first render text")
  expect(editable, bo.modifiable, "authorized write restores the exact scratch lock")

  buf.detach(bufnr, decoration)
  buf.detach(bufnr, writer)
  expect_unclaimed()
  expect_error("released " .. mode .. " writer cannot use the cached doc", function()
    render.apply(bufnr, ns, doc)
  end)
  local replacement = buf.attach(bufnr, mode, { ns = ns })
  buf.detach(bufnr, writer)
  assert(rawequal(replacement, buf.record(bufnr).writer_token), "stale detach removes no new grant")
  expect(ns, buf.record(bufnr).text_writer, "reclaimed scratch writer namespace")
  expect(1, render.apply(bufnr, ns, one_line("second claim")).writes, "reclaimed writer may render")
  expect({ "second claim" }, lines(bufnr), "owned second render text")
  expect(editable, bo.modifiable, "reclaimed write restores the exact scratch lock")

  local modifiable_at_wipeout
  api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    callback = function()
      modifiable_at_wipeout = bo.modifiable
    end,
  })
  buf.destroy(bufnr)
  expect(false, modifiable_at_wipeout, "owned scratch is locked at destruction")
  expect(false, api.nvim_buf_is_valid(bufnr), "destroy deletes owned scratch")
  expect(nil, buf.record(bufnr), "destroy removes the owned record")
end

function cases.owned_display_writer_lifecycle()
  scratch_lifecycle("owned_display")
end

function cases.owned_editable_writer_lifecycle()
  scratch_lifecycle("owned_editable")
end

function cases.same_number_new_grants()
  local ns = api.nvim_create_namespace("")
  for _, mode in ipairs({ "lent_display", "borrowed_readonly" }) do
    local b = api.nvim_get_current_buf()
    vim.b._devon_buffer = "host"
    local old = buf.attach(b, mode, { ns = ns })
    expect("host", vim.b._devon_buffer, "caller buffer variable preserved")
    local decor = buf.attach_decor(b, ns)
    vim.b.original = true
    api.nvim_buf_delete(b, { force = true })
    assert(api.nvim_get_current_buf() == b and not vim.b.original)
    api.nvim_set_current_line("HOST")
    expect(nil, buf.record(b), "a recycled number conveys no grant")
    local current = buf.attach(b, "lent_display", { ns = ns })
    local next_decor = buf.attach_decor(b, ns)
    buf.detach(b, old)
    buf.detach(b, decor)
    vim.wait(10)
    local rec = assert(buf.record(b))
    assert(rec.writer_token == current and rec.decor_ns[ns][next_decor])
    expect({ "HOST" }, lines(b), "stale cleanup preserves the replacement")
    buf.detach(b, current)
    buf.detach(b, next_decor)
    expect(nil, vim.b._devon_buffer, "last detach releases the private marker")
    vim.cmd("bwipeout!")
  end
end

function cases.dropped_display_readers()
  local b = api.nvim_get_current_buf()
  local function markers()
    return #vim.tbl_filter(function(key)
      return vim.startswith(key, "_devon_buffer")
    end, vim.tbl_keys(fn.getbufvar(b, "")))
  end
  for i = 1, 4 do
    devon.log.new({ bufnr = b })
    collectgarbage("collect")
    assert(markers() <= 1, "unused readers must not accumulate buffer markers")
  end
  local current = devon.log.new({ bufnr = b })
  devon.log.new({ bufnr = b })
  collectgarbage("collect")
  current:destroy()
  expect(0, markers(), "release the last live reader")
end

function cases.same_number_live_grants()
  local b = api.nvim_get_current_buf()
  local ns = api.nvim_create_namespace("")
  local token = buf.attach(b, "lent_display", { ns = ns })
  vim.cmd("file renamed-display")
  api.nvim_create_autocmd("BufWipeout", {
    buffer = b,
    once = true,
    command = "throw 'wipe veto'",
  })
  expect_error("vetoed wipe", function()
    api.nvim_win_call(0, function()
      api.nvim_buf_delete(b, { force = true })
    end)
  end, "wipe veto")
  vim.wait(10)
  assert(buf.record(b).writer_token == token)
  render.apply(b, ns, one_line("same display"))
  expect({ "same display" }, lines(b), "renaming or vetoing a wipe preserves the writer")
end

function cases.lent_writer_and_decoration_grants()
  local bufnr = caller_buffer({ "unchanged" })
  local writer_ns, decor_ns = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  expect_pristine_refusal(bufnr, "missing lent writer namespace", function()
    buf.attach(bufnr, "lent_display")
  end, "namespace")
  for _, invalid in ipairs({ 0, -1, 1.5, "1" }) do
    expect_pristine_refusal(
      bufnr,
      "invalid lent writer namespace " .. vim.inspect(invalid),
      function()
        buf.attach(bufnr, "lent_display", { ns = invalid })
      end,
      "namespace"
    )
  end
  expect(nil, buf.record(bufnr), "invalid writer attachments leave no record")

  local writer = buf.attach(bufnr, "lent_display", { ns = writer_ns })
  local decor_first = buf.attach_decor(bufnr, decor_ns)
  local decor_last = buf.attach_decor(bufnr, decor_ns)
  api.nvim_buf_set_extmark(bufnr, decor_ns, 0, 0, { end_col = 9, hl_group = "Search" })
  local rec = assert(buf.record(bufnr))
  expect(false, rec.owned, "lent caller remains non-owned")
  expect("lent_display", rec.mode, "lent caller mode")
  expect(writer_ns, rec.text_writer, "only the lent writer namespace can write")
  assert(rawequal(writer, rec.writer_token), "lent writer grant identity")
  expect(
    { [decor_first] = true, [decor_last] = true },
    rec.decor_ns[decor_ns],
    "shared decorations"
  )

  local foreign_ns = api.nvim_create_namespace("")
  for _, ns in ipairs({ writer_ns, foreign_ns }) do
    expect_pristine_refusal(bufnr, "duplicate lent writer namespace " .. ns, function()
      buf.attach(bufnr, "lent_display", { ns = ns })
    end)
  end
  expect_pristine_refusal(bufnr, "borrow conflicts with the live lent writer", function()
    buf.attach(bufnr, "borrowed_readonly")
  end)
  expect(rec, buf.record(bufnr), "failed grants leave lent ownership unchanged")

  local function apply_decoration()
    render.apply(bufnr, decor_ns, one_line("unchanged", "Search"))
  end
  expect_pristine_refusal(
    bufnr,
    "decoration namespace with identical text and span",
    apply_decoration
  )
  buf.detach(bufnr, decor_first)
  local after_detach = assert(buf.record(bufnr))
  expect({ [decor_last] = true }, after_detach.decor_ns[decor_ns], "detach releases only one grant")
  assert(rawequal(writer, after_detach.writer_token), "decoration detach preserves the writer")
  buf.detach(bufnr, decor_first)
  expect(after_detach, buf.record(bufnr), "decoration double-detach has no effect")
  expect_pristine_refusal(bufnr, "remaining decoration cannot write", apply_decoration)

  local decoration_marks = extmarks(bufnr, decor_ns)
  expect(0, render.apply(bufnr, writer_ns, one_line("unchanged")).writes, "lent identical text")
  expect(decoration_marks, extmarks(bufnr, decor_ns), "writer preserves the decoration namespace")
  expect("DevonOk", extmarks(bufnr, writer_ns)[1][4].hl_group, "writer sets its own highlight")
  buf.detach(bufnr, decor_last)
  expect({}, buf.record(bufnr).decor_ns, "final decoration detach prunes its namespace")
  buf.detach(bufnr, writer)
  buf.detach(bufnr, writer)
  expect(nil, buf.record(bufnr), "last lent token detach drops the record idempotently")
  expect(true, api.nvim_buf_is_valid(bufnr), "detaching lent grants keeps the caller alive")
end

function cases.unregistered_locked_and_writable()
  local locked = caller_buffer({ "caller" })
  local ns = api.nvim_create_namespace("")
  vim.bo[locked].modifiable = false
  expect_pristine_refusal(locked, "locked unregistered buffer", function()
    render.apply(locked, ns, one_line("caller"))
  end)
  expect(nil, buf.record(locked), "denied locked caller stays unregistered")
  expect_unregistered_write(caller_buffer({ "caller" }), ns)
end

function cases.locked_noop_span_update_and_write_failure()
  local bufnr, ns = buf.create_scratch(), api.nvim_create_namespace("")
  buf.attach(bufnr, "owned_display", { ns = ns })
  local doc = one_line("original")
  local changes = watch_modifiable()
  expect(1, render.apply(bufnr, ns, doc).writes, "initial locked text patch")
  expect({ true, false }, changes, "OptionSet observes the write unlock and restore")
  changes[1], changes[2] = nil, nil

  local before = buffer_state(bufnr)
  expect(0, render.apply(bufnr, ns, vim.deepcopy(doc)).writes, "identical locked document")
  expect(before, buffer_state(bufnr), "identical locked render preserves buffer state")
  expect({}, changes, "identical locked render has zero modifiable events")

  local span_only = one_line("original", "DevonWarn")
  expect(0, render.apply(bufnr, ns, span_only).writes, "locked span-only render has zero writes")
  expect(before.tick, api.nvim_buf_get_changedtick(bufnr), "locked span-only render preserves tick")
  expect(
    "DevonWarn",
    extmarks(bufnr, ns)[1][4].hl_group,
    "locked span-only render changes the span"
  )
  expect({}, changes, "locked span-only render has zero modifiable events")
  expect(false, vim.bo[bufnr].modifiable, "span-only render leaves the scratch locked")

  before = buffer_state(bufnr)
  local injected = false
  with_replacement(api, "nvim_buf_set_text", function()
    return function(target)
      expect(bufnr, target, "write failure targets the owned scratch")
      expect(true, vim.bo[target].modifiable, "scratch is unlocked during the failing write")
      injected = true
      error("injected text write failure")
    end
  end, function()
    expect_error("locked scratch write failure", function()
      render.apply(bufnr, ns, one_line("replacement"))
    end, "injected text write failure")
  end)
  expect(true, injected, "actual text write was attempted")
  expect({ true, false }, changes, "failed write restores modifiable")
  expect(before, buffer_state(bufnr), "failed write leaves the original text and spans")

  -- Keep the same tick and mark count so a stale cached no-op cannot repair this span.
  local mark = extmarks(bufnr, ns)[1]
  api.nvim_buf_set_extmark(bufnr, ns, 0, 0, { id = mark[1], end_col = 8, hl_group = "Search" })
  expect(before.tick, api.nvim_buf_get_changedtick(bufnr), "injected span drift preserves tick")
  expect(0, render.apply(bufnr, ns, span_only).writes, "recovery needs no text writes")
  expect("DevonWarn", extmarks(bufnr, ns)[1][4].hl_group, "retry rebuilds the invalidated cache")
  expect(false, vim.bo[bufnr].modifiable, "scratch stays locked after recovery")
end

function cases.lent_undo_and_destroy_isolation()
  local bufnr, ns = caller_buffer(), api.nvim_create_namespace("")
  api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].undolevels = 100
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller first" })
  vim.cmd("let &l:undolevels = &l:undolevels")
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller second" })
  buf.attach(bufnr, "lent_display", { ns = ns })
  vim.bo[bufnr].modifiable = false
  expect(1, render.apply(bufnr, ns, one_line("devon update")).writes, "locked lent writer")
  expect(false, vim.bo[bufnr].modifiable, "lent write restores caller's lock")
  expect(100, vim.bo[bufnr].undolevels, "lent write preserves caller's undolevels")

  vim.bo[bufnr].modifiable = true
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller third" })
  for _, expected in ipairs({ "devon update", "caller second", "caller first", "" }) do
    vim.cmd("silent undo")
    expect({ expected }, lines(bufnr), "lent undo traverses independent caller and Devon blocks")
  end
  for _, expected in ipairs({ "caller first", "caller second", "devon update", "caller third" }) do
    vim.cmd("silent redo")
    expect({ expected }, lines(bufnr), "lent redo preserves caller history")
  end

  local before = buffer_state(bufnr)
  buf.destroy(bufnr)
  assert(api.nvim_buf_is_valid(bufnr), "destroy must preserve a lent buffer")
  expect(before, buffer_state(bufnr), "destroy preserves lent content and options")
end

local function large_lent_fixture()
  local bufnr, ns = caller_buffer(), api.nvim_create_namespace("")
  buf.attach(bufnr, "lent_display", { ns = ns })
  local doc = { lines = {} }
  for row = 1, 500 do
    local id = ("row-%03d"):format(row)
    doc.lines[row] = devon.text.compile({ { id, "DevonOk" }, " body" }, { id = id })
  end
  render.apply(bufnr, ns, doc)
  return bufnr, ns, doc
end

local function expect_unchanged_row_marks(before, after, changed_row)
  expect(500, #before, "initial 500-row extmark count")
  expect(500, #after, "updated 500-row extmark count")
  for row, mark in ipairs(after) do
    expect(row - 1, mark[2], "extmark row " .. row)
    if row ~= changed_row then
      expect(before[row][1], mark[1], "untouched extmark ID at row " .. row)
    end
  end
end

function cases.mixed_script_byte_spans()
  local prefix, chunk = "EN\t漢\1", "ไทย ｶﾞ e\u{0301}"
  local line = devon.text.compile({ prefix, { chunk, "DevonAccent" } })
  expect("EN 漢 " .. chunk, line.text, "normalized multilingual text")
  expect({ { #"EN 漢 ", #line.text, hl = "DevonAccent" } }, line.spans, "UTF-8 byte offsets")
  for _, ambi in ipairs({ "single", "double" }) do
    vim.o.ambiwidth = ambi
    for width = 0, vim.fn.strdisplaywidth(line.text) do
      local fitted = devon.text.compile(devon.text.fit({ line.text }, width)).text
      assert(vim.fn.strdisplaywidth(fitted) <= width, vim.inspect({ width, fitted }))
      assert(vim.fn.strtrans(fitted) == fitted)
    end
  end
end

function cases.large_noop_and_span_diff()
  local bufnr, ns, doc = large_lent_fixture()
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local before = extmarks(bufnr, ns)
  local update = vim.deepcopy(doc)
  expect(0, render.apply(bufnr, ns, update).writes, "500-row identical render")
  expect(
    tick,
    api.nvim_buf_get_changedtick(bufnr),
    "500-row identical render preserves changedtick"
  )
  expect(before, extmarks(bufnr, ns), "500-row identical render preserves all extmarks")

  api.nvim_buf_set_mark(bufnr, "a", 400, 1, {})
  local changed_row = 251
  update.lines[changed_row].spans[1].hl = "DevonWarn"
  expect(0, render.apply(bufnr, ns, update).writes, "500-row single-span edit")
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "single-span edit preserves changedtick")
  local after = extmarks(bufnr, ns)
  expect("DevonWarn", after[changed_row][4].hl_group, "single changed span")
  expect_unchanged_row_marks(before, after, changed_row)
  expect({ 400, 1 }, api.nvim_buf_get_mark(bufnr, "a"), "mark after span edit")
  update.lines[changed_row].text = update.lines[changed_row].text .. " ภาษาไทย"
  expect(1, render.apply(bufnr, ns, update).writes, "one row changes")
  expect({ 400, 1 }, api.nvim_buf_get_mark(bufnr, "a"), "mark after text edit")
  expect_unchanged_row_marks(after, extmarks(bufnr, ns), changed_row)
end

function cases.large_span_diff_after_external_edit()
  local bufnr, ns, doc = large_lent_fixture()
  -- Updating an unrelated row diverges its extmark ID from a fresh namespace's row numbering.
  -- A full rebuild can otherwise recycle the same IDs and hide the regression.
  local primed = vim.deepcopy(doc)
  primed.lines[87].spans[1].hl = "DevonDim"
  render.apply(bufnr, ns, primed)
  local before = extmarks(bufnr, ns)
  local changed_row = 251
  local update = vim.deepcopy(primed)
  local row = update.lines[changed_row]
  local last = #row.text
  assert(last - 1 >= row.spans[1][2], "external byte edit is outside the span")
  api.nvim_buf_set_text(bufnr, changed_row - 1, last - 1, changed_row - 1, last, { "!" })
  local tick = api.nvim_buf_get_changedtick(bufnr)

  row.text = row.text:sub(1, -2) .. "!"
  row.spans[1].hl = "DevonWarn"
  expect(0, render.apply(bufnr, ns, update).writes, "span update reuses the live external text")
  expect(
    tick,
    api.nvim_buf_get_changedtick(bufnr),
    "span update does not rewrite the external edit"
  )
  local after = extmarks(bufnr, ns)
  expect("DevonWarn", after[changed_row][4].hl_group, "changed span after caller edit")
  expect_unchanged_row_marks(before, after, changed_row)
end

function cases.same_row_utf8_patch_preserves_marks()
  local bufnr = caller_buffer()
  local ns, foreign = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  local prefix, suffix = "前:", ":tail"
  -- The replacement shares UTF-8 prefix bytes with 界 and adds two bytes to the row.
  local old, new = prefix .. "界" .. suffix, prefix .. "畝é" .. suffix
  render.apply(bufnr, ns, one_line(old))
  local tail = #prefix + #"界:"
  local before_id = api.nvim_buf_set_extmark(bufnr, foreign, 0, 0, { end_col = #"前" })
  local after_id = api.nvim_buf_set_extmark(bufnr, foreign, 0, tail, { end_col = #old })
  api.nvim_buf_set_mark(bufnr, "a", 1, 0, {})
  api.nvim_buf_set_mark(bufnr, "z", 1, tail, {})
  api.nvim_buf_set_mark(bufnr, "e", 1, vim.v.maxcol, {})

  local calls = {}
  local result = with_replacement(api, "nvim_buf_set_text", function(original)
    return function(target, ...)
      expect(bufnr, target, "minimal patch targets the fixture buffer")
      calls[#calls + 1] = { ... }
      return original(target, ...)
    end
  end, function()
    return render.apply(bufnr, ns, one_line(new))
  end)
  expect(1, result.writes, "one changed UTF-8 row costs one write")
  expect({ { 0, #prefix, 0, #prefix + #"界", { "畝é" } } }, calls, "UTF-8 byte-safe set_text")
  expect({ new }, lines(bufnr), "minimal patch text")
  local new_tail = #prefix + #"畝é:"
  local marks = extmarks(bufnr, foreign)
  expect(2, #marks, "foreign marks on both sides of the edit survive")
  expect(
    { before_id, 0, 0, #"前" },
    { marks[1][1], marks[1][2], marks[1][3], marks[1][4].end_col },
    "unchanged multibyte prefix mark"
  )
  expect(
    { after_id, 0, new_tail, #new },
    { marks[2][1], marks[2][2], marks[2][3], marks[2][4].end_col },
    "suffix mark follows the byte shift"
  )
  expect({ 1, 0 }, api.nvim_buf_get_mark(bufnr, "a"), "named mark on prefix survives")
  expect(
    { 1, new_tail },
    api.nvim_buf_get_mark(bufnr, "z"),
    "named mark on suffix follows the edit"
  )
  expect({ 1, vim.v.maxcol }, api.nvim_buf_get_mark(bufnr, "e"), "end-of-line mark survives growth")
  render.apply(bufnr, ns, one_line(old))
  expect({ 1, vim.v.maxcol }, api.nvim_buf_get_mark(bufnr, "e"), "end-of-line mark survives shrink")
  expect({ 1, tail }, api.nvim_buf_get_mark(bufnr, "z"), "suffix mark follows the reverse edit")
end

function cases.structural_splices_preserve_retained_rows()
  local bufnr = caller_buffer()
  local ns, foreign = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  local original = { "head", "keep first", "keep middle", "keep last", "tail" }
  local expanded = {
    "head",
    "new top",
    "keep first",
    "keep middle",
    "new bottom A",
    "new bottom B",
    "keep last",
    "tail",
  }
  local function document(contents)
    local doc = { lines = {} }
    for row, value in ipairs(contents) do
      doc.lines[row] = { text = value, id = value, spans = { { 0, #value, hl = "DevonOk" } } }
    end
    return doc
  end

  render.apply(bufnr, ns, document(original))
  local initial = extmarks(bufnr, ns)
  local first = api.nvim_buf_set_extmark(bufnr, foreign, 1, 2, {})
  local last = api.nvim_buf_set_extmark(bufnr, foreign, 3, 2, {})
  api.nvim_buf_set_mark(bufnr, "a", 2, 2, {})
  api.nvim_buf_set_mark(bufnr, "z", 4, 2, {})

  local function apply_splices(contents, expected_writes, retained_rows)
    local calls = {}
    local result = with_replacement(api, "nvim_buf_set_lines", function(original_write)
      return function(target, start, stop, strict, replacement)
        expect(bufnr, target, "splice targets the fixture buffer")
        calls[#calls + 1] = { start, stop, replacement }
        return original_write(target, start, stop, strict, replacement)
      end
    end, function()
      return render.apply(bufnr, ns, document(contents))
    end)
    expect(#expected_writes, result.writes, "one write per changed whole-line run")
    expect(expected_writes, calls, "whole-line runs splice bottom-up")
    expect(contents, lines(bufnr), "structural patch leaves the expected lines")
    for old_row, new_row in ipairs(retained_rows) do
      local mark = api.nvim_buf_get_extmark_by_id(bufnr, ns, initial[old_row][1], {})
      expect({ new_row - 1, 0 }, mark, "renderer extmark follows retained row " .. old_row)
      expect(original[old_row], result.selection.id_at(new_row), "selection follows retained row")
    end
    expect(#contents, #extmarks(bufnr, ns), "deleted rows leave no stale render spans")
    expect(
      { retained_rows[2] - 1, 2 },
      api.nvim_buf_get_extmark_by_id(bufnr, foreign, first, {}),
      "foreign extmark follows first retained row"
    )
    expect(
      { retained_rows[4] - 1, 2 },
      api.nvim_buf_get_extmark_by_id(bufnr, foreign, last, {}),
      "foreign extmark follows last retained row"
    )
    expect(
      { retained_rows[2], 2 },
      api.nvim_buf_get_mark(bufnr, "a"),
      "first named mark follows the splice"
    )
    expect(
      { retained_rows[4], 2 },
      api.nvim_buf_get_mark(bufnr, "z"),
      "last named mark follows the splice"
    )
  end

  apply_splices(
    expanded,
    { { 3, 3, { "new bottom A", "new bottom B" } }, { 1, 1, { "new top" } } },
    { 1, 3, 4, 7, 8 }
  )
  apply_splices(original, { { 4, 6, {} }, { 1, 2, {} } }, { 1, 2, 3, 4, 5 })
end

function cases.document_validation_is_atomic()
  local bufnr, ns = caller_buffer({ "caller" }), api.nvim_create_namespace("")
  local leading = { text = "would replace the caller's first line", id = "duplicate" }
  for _, bounds in ipairs({ { 2, 4 }, { 1, 3 } }) do
    local doc = {
      lines = {
        leading,
        {
          text = "a界é",
          spans = { { [1] = bounds[1], [2] = bounds[2], hl = "DevonOk" } },
        },
      },
    }
    expect_pristine_refusal(bufnr, "mid-codepoint byte range " .. vim.inspect(bounds), function()
      render.apply(bufnr, ns, doc, { padding = 2 })
    end, "UTF-8")
  end
  expect_pristine_refusal(bufnr, "duplicate row ID", function()
    render.apply(bufnr, ns, { lines = { leading, { text = "second", id = "duplicate" } } })
  end, "duplicate")
end

local function expect_selection(selection, rows)
  for row, expected in ipairs(rows) do
    expect(expected.id, selection.id_at(row), "selection ID at 1-based row " .. row)
    expect(expected.meta, selection.item_at(row), "selection metadata at 1-based row " .. row)
  end
  for _, row in ipairs({ 0, #rows + 1 }) do
    expect(nil, selection.id_at(row), "no out-of-range selection ID")
    expect(nil, selection.item_at(row), "no out-of-range selection metadata")
  end
  for _, hook in ipairs({ "col_at", "ids_in_range", "marked_ids" }) do
    expect(nil, selection[hook], hook .. " has no runtime producer")
  end
end

function cases.padded_utf8_stack_and_selection()
  local bufnr = caller_buffer()
  local ns, comparison = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  vim.opt.shortmess:append("I")
  vim.o.termguicolors = true
  api.nvim_set_current_buf(bufnr)
  api.nvim_set_hl(0, "Red", { fg = 0xff0000, ctermfg = 9 })
  api.nvim_set_hl(0, "Green", { fg = 0x00ff00, ctermfg = 10 })
  api.nvim_set_hl(0, "Blue", { fg = 0x0000ff, ctermfg = 12 })
  api.nvim_set_hl(0, "Bold", { bold = true })
  api.nvim_set_hl(0, "BlueBold", { fg = 0x0000ff, ctermfg = 12, bold = true })
  api.nvim_set_hl(0, "LowerPriority", { fg = 0xffff00, ctermfg = 11 })
  api.nvim_set_hl(0, "HigherPriority", { fg = 0x00ffff, ctermfg = 14 })
  api.nvim_set_hl(0, "HigherPriorityBold", { fg = 0x00ffff, ctermfg = 14, bold = true })

  local body = "x界y界z"
  local first, last = #"x", #"x界y界"
  local groups = { "Red", "Green", "Blue", "Bold" }
  ---@type DevonSpan
  local stack = { [1] = first, [2] = last, hl = groups, priority = 222 }
  local doc = {
    lines = {
      { text = body, id = "z-first", meta = { value = "first" }, spans = { stack } },
      { text = body, id = "a-second", meta = { value = "second" } },
    },
  }
  local padding = 2
  local opts = { padding = padding }
  local result = render.apply(bufnr, ns, doc, opts)
  expect({ "  " .. body, "  " .. body }, lines(bufnr), "leading-only padding with no filler rows")
  expect_selection(result.selection, doc.lines)

  local marks = extmarks(bufnr, ns)
  assert(#marks > 0, "highlight stack produces extmarks")
  for _, mark in ipairs(marks) do
    local detail = mark[4]
    expect(
      { 0, first + padding, 0, last + padding },
      { mark[2], mark[3], detail.end_row, detail.end_col },
      "caller-built UTF-8 span shifts both byte boundaries"
    )
    expect(222, detail.priority, "explicit priority on the highlight stack")
  end

  local start_col, middle_col, end_col = first + padding, #"x界y" + padding, last + padding
  api.nvim_buf_set_extmark(bufnr, comparison, 0, start_col, {
    end_col = #"x界" + padding,
    hl_group = "LowerPriority",
    priority = 221,
  })
  api.nvim_buf_set_extmark(bufnr, comparison, 0, middle_col, {
    end_col = end_col,
    hl_group = "HigherPriority",
    priority = 223,
  })
  api.nvim_buf_set_extmark(
    bufnr,
    comparison,
    1,
    start_col,
    { end_col = #"x界" + padding, hl_group = "BlueBold" }
  )
  api.nvim_buf_set_extmark(
    bufnr,
    comparison,
    1,
    middle_col,
    { end_col = end_col, hl_group = "HigherPriorityBold" }
  )

  -- Compare actual screen attributes with known reference cells in the next row.
  local left, right =
    padding + fn.strdisplaywidth("x") + 1, padding + fn.strdisplaywidth("x界y") + 1
  local function expect_priority(order)
    vim.cmd("redraw!")
    for _, row in ipairs({ 1, 2 }) do
      expect("界", fn.screenstring(row, left), "left comparison cell")
      expect("界", fn.screenstring(row, right), "right comparison cell")
    end
    local blue, higher = fn.screenattr(2, left), fn.screenattr(2, right)
    assert(blue > 0 and higher > 0 and blue ~= higher, "comparison colors must differ")
    expect(blue, fn.screenattr(1, left), "blue survives bold and priority 221 " .. order)
    expect(higher, fn.screenattr(1, right), "priority 223 sets the color and keeps bold " .. order)
  end
  expect_priority("when competing marks are inserted after the stack")
  render.clear(bufnr, ns)
  render.apply(bufnr, ns, doc, opts)
  expect_priority("when competing marks are inserted before the stack")

  local tick = api.nvim_buf_get_changedtick(bufnr)
  doc.lines[2].id, doc.lines[2].meta = "changed-id", { value = "changed metadata" }
  result = render.apply(bufnr, ns, doc, opts)
  expect(0, result.writes, "metadata-only document update does not write text")
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "metadata-only update preserves changedtick")
  expect_selection(result.selection, doc.lines)
end

function cases.stale_tick_rereads_live_text()
  local bufnr, ns = caller_buffer(), api.nvim_create_namespace("")
  local doc = one_line("before")
  render.apply(bufnr, ns, doc)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  api.nvim_buf_set_text(bufnr, 0, 0, 0, 1, { "B" })
  assert(api.nvim_buf_get_changedtick(bufnr) ~= tick, "caller edit creates a stale tick")
  expect(1, render.apply(bufnr, ns, doc).writes, "render repairs text that drifted from its cache")
  expect({ "before" }, lines(bufnr), "original desired text is restored")

  api.nvim_buf_set_text(bufnr, 0, 0, 0, 1, { "B" })
  tick = api.nvim_buf_get_changedtick(bufnr)
  expect(0, render.apply(bufnr, ns, one_line("Before")).writes, "matching live text needs no write")
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "matching live text preserves changedtick")
end

function cases.clear_cache_and_empty_doc()
  local bufnr = caller_buffer()
  local ns, foreign = api.nvim_create_namespace(""), api.nvim_create_namespace("")
  api.nvim_set_current_buf(bufnr)
  local doc = one_line("one")
  doc.lines[1].id, doc.lines[1].meta = "one", { index = 1 }
  expect_selection(render.apply(0, ns, doc).selection, doc.lines)
  api.nvim_buf_set_extmark(bufnr, foreign, 0, 1, { end_col = 2, hl_group = "Search" })
  local before_foreign = extmarks(bufnr, foreign)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local mark_id = extmarks(bufnr, ns)[1][1]
  render.clear(0, ns)
  expect({}, extmarks(bufnr, ns), "clear removes render namespace extmarks")
  expect(before_foreign, extmarks(bufnr, foreign), "clear preserves foreign namespace")
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "clear preserves changedtick")

  api.nvim_buf_set_extmark(bufnr, ns, 0, 0, { id = mark_id, end_col = 3, hl_group = "Search" })
  expect(0, render.apply(bufnr, ns, doc).writes, "first render after clear has unchanged text")
  expect("DevonOk", extmarks(bufnr, ns)[1][4].hl_group, "clear discards the cached span")

  local empty = render.apply(bufnr, ns, { lines = {} }, { padding = 3 })
  expect({ "" }, lines(bufnr), "empty document renders one physical blank line")
  expect_selection(empty.selection, { {} })
  expect({}, extmarks(bufnr, ns), "empty document clears render highlights")
end

function cases.allocate_columns()
  local columns = {
    { id = "label", title = "Label", min_width = 3, priority = 9, flex = 1 },
    { id = "bytes", title = "Bytes", width = 6, min_width = 6, priority = 8 },
    { id = "tag", title = "Tag", max_width = 5, min_width = 2, priority = 1 },
    { id = "note", title = "Note", min_width = 4, priority = 5, flex = 2 },
  }
  local raw_widths, opts = { label = 5, bytes = 12, tag = 8, note = 1 }, { gap = 2 }
  local inputs = vim.deepcopy({ columns, raw_widths, opts })
  local before = editor_state()
  local all = { "label", "bytes", "tag", "note" }

  local function allocation(available, visible, widths, label, settings)
    local result = render.allocate_columns(columns, raw_widths, available, settings or opts)
    local ids = vim.tbl_map(function(column)
      return column.id
    end, result.visible)
    expect(visible, ids, label .. " visible columns in input order")
    expect(#columns - #visible, result.hidden_count, label .. " +N cols count")
    expect(widths, result.widths, label .. " display widths")
  end

  allocation(
    26,
    all,
    { label = 5, bytes = 6, tag = 5, note = 4 },
    "fixed and capped natural widths"
  )
  allocation(
    32,
    all,
    { label = 7, bytes = 6, tag = 5, note = 8 },
    "extra cells follow flex weights"
  )
  allocation(
    17,
    all,
    { label = 5, bytes = 6, tag = 2, note = 4 },
    "gap-free budget keeps every column",
    { gap = 0 }
  )
  allocation(
    17,
    { "label", "bytes", "note" },
    { label = 3, bytes = 6, note = 4 },
    "two-cell separators make the lowest priority column drop",
    { sep_width = 2 }
  )
  allocation(11, { "label", "bytes" }, { label = 3, bytes = 6 }, "narrow allocation shows +2 cols")
  expect(inputs, { columns, raw_widths, opts }, "allocator preserves inputs")

  columns[1].priority = -1
  allocation(3, { "label" }, { label = 3 }, "first column is required despite its lower priority")
  expect(before, editor_state(), "column allocation adds no highlights or autocmds")
end

function cases.column_shrink_respects_priority()
  local columns = {
    { id = "name", title = "Name", width = 4, priority = 10 },
    { id = "low", title = "Low", min_width = 2, priority = 1 },
    { id = "high", title = "High", min_width = 4, priority = 9 },
  }
  local result = render.allocate_columns(columns, { 4, 5, 7 }, 15)
  expect(0, result.hidden_count, "all columns fit when the lowest priority column shrinks")
  expect(columns, result.visible, "shrinking preserves the visible order")
  expect(
    { name = 4, low = 2, high = 7 },
    result.widths,
    "shrinking favors priority over input order"
  )
end

function cases.column_width_constraints()
  expect_error("duplicate column IDs", function()
    render.allocate_columns(
      { { id = "label", title = "A" }, { id = "label", title = "B" } },
      {},
      12
    )
  end, "duplicate")

  local columns = {
    { id = "label", title = "Name", min_width = 3, priority = 10 },
    { id = "fixed", title = "Size", width = 6, min_width = 1, priority = 1 },
  }
  local result = render.allocate_columns(columns, { label = 6, fixed = 2 }, 10)
  expect(columns, result.visible, "both columns fit with the fixed width intact")
  expect({ label = 3, fixed = 6 }, result.widths, "min_width cannot shrink a fixed width")

  columns = { { id = "label", title = "A", min_width = 4 }, { id = "detail", title = "Id" } }
  local raw_widths = { label = 1, detail = 2 }
  result = render.allocate_columns(columns, raw_widths, 12)
  expect(
    { label = 9, detail = 2 },
    result.widths,
    "the primary column takes leftover width by default"
  )
  columns[1].flex = 0
  result = render.allocate_columns(columns, raw_widths, 12)
  expect(
    { label = 4, detail = 2 },
    result.widths,
    "explicit flex zero preserves the minimum for a short value"
  )

  result = render.allocate_columns(
    { { id = "label", title = "A\tB", flex = 0 } },
    { label = 3 },
    12
  )
  expect(
    { label = 3 },
    result.widths,
    "pre-measured width takes precedence over an unnormalized title"
  )
end

function cases.raw_yank_register_isolation()
  local clipboard = {
    ["+"] = { { "caller plus" }, "v" },
    ["*"] = { { "caller star" }, "v" },
  }
  local calls = {}
  local function copy(register)
    return function(contents, regtype)
      calls[#calls + 1] = "copy " .. register
      clipboard[register] = { contents, regtype }
    end
  end
  local function paste(register)
    return function()
      calls[#calls + 1] = "paste " .. register
      return clipboard[register]
    end
  end
  vim.g.clipboard = {
    name = "Offline Devon test clipboard",
    copy = { ["+"] = copy("+"), ["*"] = copy("*") },
    paste = { ["+"] = paste("+"), ["*"] = paste("*") },
    cache_enabled = 0,
  }
  vim.o.clipboard = "unnamed,unnamedplus"
  local clipboard_option, initial_registers = vim.o.clipboard, vim.deepcopy(clipboard)
  local option_changes = 0
  api.nvim_create_autocmd("OptionSet", {
    pattern = "clipboard",
    callback = function()
      option_changes = option_changes + 1
    end,
  })
  expect("caller plus", fn.getreg("+"), "fake + register is wired to its provider")
  expect("caller star", fn.getreg("*"), "fake * register is wired to its provider")
  expect({ "paste +", "paste *" }, calls, "test clipboard observes register reads")
  calls = {}

  local raw = "first\t界\1\nsecond\r\27\127\n"
  local explicit = "\t\2raw\nsecond\n\n"
  local embedded_nuls = "a\0b\nc\0d\n"
  for _, entry in ipairs({ { "buf.yank", buf.yank }, { "devon.yank", devon.yank } }) do
    local name, yank = unpack(entry)
    expect("function", type(yank), name .. " is exported")
    fn.setreg("a", "caller named")
    fn.setreg('"', "caller unnamed")
    yank(raw)
    expect(raw, fn.getreg('"'), name .. " keeps raw bytes in the unnamed register")
    expect("caller named", fn.getreg("a"), name .. " leaves named registers alone by default")
    yank(explicit, {})
    expect(explicit, fn.getreg('"'), name .. " empty options use the unnamed register")

    yank(raw, { register = "a" })
    expect(raw, fn.getreg("a"), name .. " keeps raw bytes in the explicit register")
    expect(explicit, fn.getreg('"'), name .. " explicit yank leaves the unnamed register alone")
    yank(embedded_nuls)
    local register_lines = vim.tbl_map(function(line)
      -- In the register list, embedded newlines represent NUL bytes within a line.
      return (line:gsub("\n", "\0"))
    end, fn.getreg('"', 1, true))
    expect(embedded_nuls, table.concat(register_lines, "\n"), name .. " round-trips embedded NULs")
    expect(clipboard_option, vim.o.clipboard, name .. " preserves the clipboard option")
    expect(0, option_changes, name .. " never sets the clipboard option")
    expect({}, calls, name .. " performs no clipboard provider reads or writes")
    expect(initial_registers, clipboard, name .. " preserves both clipboard registers")
  end
end

function cases.request_guard_scopes()
  local request = guard.new()
  local t1 = request:next()
  local named_default = request:next("default")
  local lookup = request:next("lookup")
  expect(true, request:is_current(t1), "unscoped request is current")
  expect(true, request:is_current(named_default, "default"), "named default request is current")

  local t2 = request:next()
  assert(t2 > t1, "request generations advance")
  expect(false, request:is_current(t1), "next invalidates the old request")
  expect(true, request:is_current(t2), "next publishes the replacement request")
  expect(true, request:is_current(named_default, "default"), "named default is independent")
  expect(true, request:is_current(lookup, "lookup"), "other named scope is independent")

  request:cancel("default")
  expect(false, request:is_current(named_default, "default"), "scoped cancel invalidates its token")
  expect(true, request:is_current(t2), "named default cancel preserves the unscoped token")
  expect(true, request:is_current(lookup, "lookup"), "scoped cancel preserves other scopes")
  named_default = request:next("default")
  request:cancel()
  expect(false, request:is_current(t2), "cancel invalidates the current unscoped request")
  expect(
    false,
    request:is_current(named_default, "default"),
    "unscoped cancel invalidates named default"
  )
  expect(
    false,
    request:is_current(lookup, "lookup"),
    "unscoped cancel invalidates other named scopes"
  )
  expect(true, request:is_current(request:next()), "a new request works after cancellation")
end

function cases.independent_cancel_tokens()
  local token, sibling = guard.token(), guard.token()
  local request = guard.new()
  local calls = {}
  local unsubscribe = token:on_cancel(function()
    calls[#calls + 1] = "unsubscribed"
  end)
  token:on_cancel(function()
    expect(true, token:is_cancelled(), "listener sees the cancelled state")
    calls[#calls + 1] = "active"
  end)
  unsubscribe()
  unsubscribe()
  expect(false, token:is_cancelled(), "token starts uncancelled")
  expect({}, calls, "listener registration and unsubscribe do not notify")

  request:next()
  request:cancel()
  expect(false, token:is_cancelled(), "request invalidation does not cancel a separate token")
  local current = request:next()
  token:cancel()
  token:cancel()
  expect(true, token:is_cancelled(), "token records cancellation")
  expect(false, sibling:is_cancelled(), "token cancellation is independent")
  expect(true, request:is_current(current), "token cancellation does not invalidate a request")
  expect({ "active" }, calls, "only subscribed listeners fire once")

  local late_unsubscribe = token:on_cancel(function()
    calls[#calls + 1] = "late"
  end)
  late_unsubscribe()
  token:cancel()
  expect({ "active", "late" }, calls, "late listener sees cancellation exactly once")
end

local function scheduled_checkpoint()
  local reached = false
  vim.schedule(function()
    reached = true
  end)
  assert(
    vim.wait(2000, function()
      return reached
    end, 1),
    "scheduled checkpoint did not run"
  )
end

local function display_context(bufnr, winid, set_right_chrome)
  local dispose = guard.token()
  local ctx = {
    pane = "rows",
    bufnr = bufnr,
    winid = winid,
    attachment = "lent_display",
    role = "panel",
    generation = 1,
    on_dispose = function(callback)
      return dispose:on_cancel(callback)
    end,
    _set_right_chrome = set_right_chrome,
  }
  return ctx, dispose
end

local function fixture_row(id, label, data)
  return { id = id, cells = { label = label }, data = data }
end

local function table_engine(opts, build_doc, raw_chrome)
  return render._new_row_engine({
    kind = "table",
    opts = opts,
    raw_chrome = raw_chrome,
    build_doc = function(dataset, ctx)
      local doc = { lines = { devon.text.compile({ { "Label", "DevonHeader" } }) } }
      for _, row in ipairs(dataset.ordered_inputs) do
        local fragments = { row.cells.label }
        doc.lines[#doc.lines + 1] =
          devon.text.compile(devon.text.fit(fragments, ctx.width), { id = row.id })
      end
      return doc, build_doc and build_doc(ctx)
    end,
  })
end

local function drain_row_engine(engine)
  assert(
    vim.wait(2000, function()
      return not engine.paint_pending and not engine.pending_recovery and not engine.cursor_pending
    end, 1),
    "row engine work did not drain"
  )
  scheduled_checkpoint()
end

function cases.row_engine_accepted_membership_and_committed_selection()
  local bufnr = caller_buffer({ "unpainted" })
  local winid = api.nvim_get_current_win()
  local engine = table_engine({ bufnr = bufnr })
  local source = engine:selection_source()
  local old_item, new_item = {}, {}
  local first = { fixture_row("one", "first", old_item), fixture_row("two", "second", "second") }
  local reordered = { fixture_row("two", "SECOND", false), fixture_row("one", "FIRST", new_item) }
  local seen = {}
  local unsubscribe = engine:_on_model_change(function()
    seen[#seen + 1] = { engine:_membership("one") }
  end)
  local hidden, hidden_dispose = display_context(bufnr)
  engine:attach(hidden)
  engine:batch(function()
    engine:render(first)
    expect({ { true, true } }, seen, "hidden accepted rows notify synchronously inside a batch")
    assert(rawequal(old_item, engine:get("one").data), "get preserves the opaque payload")
    scheduled_checkpoint()
    expect({ "unpainted" }, lines(bufnr), "no text is painted while every context is hidden")
  end)
  drain_row_engine(engine)
  expect(nil, engine.effective_width, "hidden context has no usable width")
  expect(nil, source.id_at(2), "no visible projection before show")

  api.nvim_win_set_buf(winid, bufnr)
  local shown = display_context(bufnr, winid)
  engine:attach(shown)
  local allowed, token = engine._can_attach(shown)
  expect(true, allowed, "a compatible context can reuse the writer")
  assert(
    rawequal(token, buf.record(bufnr).writer_token),
    "preflight returns the exact writer token"
  )
  hidden_dispose:cancel()
  engine:detach(hidden)
  assert(
    rawequal(token, buf.record(bufnr).writer_token),
    "stale detach keeps the newer context's writer"
  )
  drain_row_engine(engine)
  expect("one", source.id_at(2), "first ready paint publishes its row IDs")
  assert(rawequal(old_item, source.item_at(2)), "first ready paint publishes its payload")
  expect(nil, source.id_at(1), "header does not participate in selection")

  engine:render(reordered)
  assert(rawequal(new_item, engine:get("one").data), "get sees the replacement immediately")
  expect("one", source.id_at(2), "selection keeps the old physical order before paint")
  assert(rawequal(old_item, source.item_at(2)), "selection keeps the old payload before paint")
  local version = engine.input_version
  expect_error("duplicate IDs", function()
    engine:render({ reordered[1], reordered[1] })
  end, "duplicate")
  expect(version, engine.input_version, "duplicate IDs cannot publish a new dataset")
  expect(2, #seen, "rejected data sends no model change notification")
  drain_row_engine(engine)
  assert(
    rawequal(source, engine:selection_source()),
    "the selection source stays live across paints"
  )
  expect("two", source.id_at(2), "new physical order publishes after commit")
  expect(false, source.item_at(2), "false is a supplied opaque payload")
  assert(rawequal(new_item, source.item_at(3)), "new payload publishes after commit")

  engine:set_state("loading", "Waiting")
  drain_row_engine(engine)
  expect({ "... Waiting" }, lines(bufnr), "loading paints a static real-text overlay")
  expect(nil, source.id_at(1), "overlay does not carry an item ID")
  engine:_replace_row(fixture_row("two", "updated offscreen", "updated"))
  drain_row_engine(engine)
  expect({ "... Waiting" }, lines(bufnr), "table update preserves the active overlay")
  expect("updated", engine:get("two").data, "overlay leaves the accepted dataset available")
  engine:set_state("ready")
  drain_row_engine(engine)
  expect("updated", source.item_at(2), "returning to ready paints the updated row")
  unsubscribe()
  unsubscribe()
  engine:destroy()
  expect({ false, false }, { engine:_membership("one") }, "destroy clears accepted membership")
  assert(api.nvim_buf_is_valid(bufnr) and not buf.record(bufnr), "destroy releases the lent grant")
end

function cases.row_engine_marks_every_active_target_before_reentrant_notifications()
  local engine = table_engine()
  local winid = api.nvim_get_current_win()
  local bufnr = caller_buffer()
  api.nvim_win_set_buf(winid, bufnr)
  engine:attach(display_context(bufnr, winid))
  local dataset = { fixture_row("a", "original", "old") }
  engine:render(dataset)
  drain_row_engine(engine)
  local source = engine:selection_source()
  local first = render._observe_target(engine, "a")
  local released = render._observe_target(engine, "a")
  released.release()
  released.release()
  local second, snapshot
  engine:_on_model_change(function()
    if not engine:get("a") and not engine.destroyed then
      snapshot = { first.invalid, second.invalid, released.invalid, source.item_at(2) }
      engine:render(dataset)
    end
  end)
  second = render._observe_target(engine, "a")
  engine:render({ fixture_row("a", "updated", "new") })
  expect(false, first.invalid or second.invalid, "content updates keep both targets")
  engine:render({})
  expect({ true, true, false, "old" }, snapshot, "both targets invalid before the first callback")
  expect({ true, true }, { engine:_membership("a") }, "the same ID was recreated")
  expect(
    { true, true },
    { first.invalid, second.invalid },
    "recreation cannot authorize old targets"
  )
  first.release()
  second.release()
  expect(nil, next(engine.targets), "all observations were released")
  local fresh = render._observe_target(engine, "a")
  expect(false, fresh.invalid, "a newly registered target sees current data")
  local destroyed
  engine:_on_model_change(function()
    destroyed = fresh.invalid
  end)
  engine:destroy()
  expect(true, destroyed, "destruction invalidates the target before listeners run")
  fresh.release()
  expect(nil, next(engine.targets), "no retained target IDs after destruction")
end

function cases.row_engine_observer_error_preserves_cursor()
  local engine = table_engine()
  engine:mount(0)
  engine:render({ fixture_row("a", "initial"), fixture_row("b", "second") })
  local source = engine:selection_source()
  local events, cursors = {}, {}
  engine:on("cursor", function(id)
    cursors[#cursors + 1] = id or "header"
  end)
  local off = source.observe(function(event)
    error(event, 0)
  end)
  source.observe(function(event)
    events[#events + 1] = event
  end)
  local ok, err = pcall(engine.coalescer.flush)
  assert(not ok and err == "read", tostring(err))
  expect({ "header" }, cursors, "commit cursor delivered despite read observer")
  ok, err = pcall(engine.select_by_id, engine, "b")
  assert(not ok and err == "invalidate", tostring(err))
  off()
  drain_row_engine(engine)
  expect({ "read", "invalidate", "read" }, events, "read still follows invalidation")
  expect({ "header", "b" }, cursors, "cursor survives invalidation error")
  engine:destroy()
end

function cases.row_engine_observer_error_preserves_recovery()
  local engine = table_engine()
  engine:mount(0)
  engine:render({ fixture_row("old", "initial") })
  drain_row_engine(engine)
  local source = engine:selection_source()
  engine:render({ fixture_row("new", "replacement") })
  local off = source.observe(function(event)
    if event == "invalidate" then
      error("observer error")
    end
  end)
  with_replacement(render, "_apply_internal", function()
    return function()
      error("write failure", 0)
    end
  end, function()
    local ok, err = pcall(engine.coalescer.flush)
    assert(not ok and err == "write failure", tostring(err))
    assert(engine.pending_recovery)
  end)
  off()
  drain_row_engine(engine)
  expect("new", source.id_at(2), "one recovery despite observer error")
  engine:destroy()
end

function cases.row_engine_single_recovery_after_intervening_write()
  local bufnr = caller_buffer()
  local winid = api.nvim_get_current_win()
  api.nvim_win_set_buf(winid, bufnr)
  local engine = table_engine()
  engine:attach(display_context(bufnr, winid))
  engine:render({ fixture_row("old", "initial", "old payload") })
  drain_row_engine(engine)
  local source = engine:selection_source()
  local commits = {}

  with_replacement(render, "_apply_internal", function(original)
    return function(...)
      local result, committed = original(...)
      commits[#commits + 1] = committed
      return result, committed
    end
  end, function()
    engine:render({ fixture_row("new", "replacement", "new payload") })
    with_replacement(api, "nvim_buf_set_text", function(original)
      return function(target, start_row, start_col, end_row, end_col, replacement)
        original(target, start_row, start_col, end_row, end_col, replacement)
        -- This write leaves live text different from the desired patch.
        original(target, start_row, 0, start_row, 0, { "intervening: " })
      end
    end, function()
      engine.coalescer.flush()
    end)
    expect({ false }, commits, "an intervening write makes the private apply result uncommitted")
    expect(nil, source.id_at(2), "failed patch invalidates the live ID lookup")
    expect(nil, source.item_at(2), "failed patch invalidates the live payload lookup")
    expect({}, engine.projection.id_to_row, "failed patch invalidates reverse row lookup")
    expect("new payload", engine:get("new").data, "failed paint leaves accepted data intact")

    assert(
      vim.wait(2000, function()
        return source.id_at(2) == "new"
      end, 1),
      "one scheduled recovery should commit the latest accepted rows"
    )
    drain_row_engine(engine)
    expect({ false, true }, commits, "a single recovery commits after the intervening write")
    expect({ "Label", "replacement" }, lines(bufnr), "recovery repairs the physical document")
    expect("new payload", source.item_at(2), "recovery republishes metadata to the original source")
  end)
  engine:destroy()
end

function cases.row_engine_partial_write_errors_consume_recovery()
  local bufnr = caller_buffer()
  local winid = api.nvim_get_current_win()
  api.nvim_win_set_buf(winid, bufnr)
  local engine = table_engine()
  local ctx = display_context(bufnr, winid)
  engine:attach(ctx)
  engine:render({ fixture_row("one", "original") })
  drain_row_engine(engine)

  local failing = { fixture_row("two", "next") }
  local source = engine:selection_source()
  local failures, calls = { {}, {} }, 0
  with_replacement(render, "_apply_internal", function(original)
    return function(...)
      calls = calls + 1
      if failures[calls] then
        api.nvim_buf_set_text(bufnr, 1, 0, 1, 0, { "partial " })
        error(failures[calls], 0)
      end
      return original(...)
    end
  end, function()
    engine:render(failing)
    for _, failure in ipairs(failures) do
      local ok, err = pcall(engine.coalescer.flush)
      assert(
        not ok and rawequal(err, failure),
        "paint rethrows the original object after invalidation"
      )
      expect(nil, source.id_at(2), "partial write invalidates the row ID")
      expect(nil, source.item_at(2), "partial write invalidates the row payload")
      expect({}, engine.projection.id_to_row, "partial write invalidates the reverse map")
    end
    engine:render(failing)
    engine:on_resize(ctx)
    drain_row_engine(engine)
    expect(2, calls, "an unchanged render and resize cannot renew exhausted recovery")

    engine:render({ fixture_row("three", "fresh input") })
    drain_row_engine(engine)
    expect(3, calls, "changed model permits a fresh paint")
    expect("three", source.id_at(2), "fresh model restores projection")
  end)
  engine:destroy()
end

function cases.row_engine_recovery_requires_exact_writer()
  for _, timing in ipairs({ "during paint", "before retry" }) do
    local bufnr = caller_buffer()
    local winid = api.nvim_get_current_win()
    api.nvim_win_set_buf(winid, bufnr)
    local engine = table_engine()
    local ctx = display_context(bufnr, winid)
    engine:attach(ctx)
    engine:render({ fixture_row("old", "initial") })
    drain_row_engine(engine)
    local owner = buf.record(bufnr)
    local source, competitor = engine:selection_source()
    local function replace_writer()
      buf.detach(bufnr, owner.writer_token)
      competitor = buf.attach(bufnr, "lent_display", { ns = owner.text_writer })
    end

    local calls = 0
    with_replacement(render, "_apply_internal", function()
      return function()
        calls = calls + 1
        if timing == "during paint" then
          replace_writer()
        end
        return { writes = 0 }, false
      end
    end, function()
      engine:render({ fixture_row("latest", timing) })
      engine.coalescer.flush()
      expect(nil, source.id_at(2), "non-commit invalidates selection on ownership loss")
      if timing == "before retry" then
        assert(engine.pending_recovery, "a live grant schedules recovery")
        replace_writer()
      else
        expect(nil, engine.pending_recovery, "a lost grant suppresses recovery scheduling")
      end
      drain_row_engine(engine)
      expect(1, calls, "a different token using the same namespace cannot deliver recovery")
      expect(false, engine._can_attach(ctx), "preflight refuses a competing same-namespace writer")
      local mark = api.nvim_buf_set_extmark(bufnr, owner.text_writer, 0, 0, {})
      engine:detach(ctx)
      assert(
        rawequal(competitor, buf.record(bufnr).writer_token),
        "old disposal preserves the successor grant"
      )
      expect(
        { 0, 0 },
        api.nvim_buf_get_extmark_by_id(bufnr, owner.text_writer, mark, {}),
        "old disposal leaves successor extmarks"
      )
    end)
    buf.detach(bufnr, competitor)
    engine:attach(display_context(bufnr, winid))
    drain_row_engine(engine)
    expect("latest", source.id_at(2), "a new compatible attachment paints the existing dataset")
    engine:destroy()
  end
end

local function fixture_window(bufnr, width, row)
  return api.nvim_open_win(bufnr, false, {
    relative = "editor",
    row = row,
    col = 0,
    width = width,
    height = 7,
    border = "none",
  })
end

local function fixture_view(winid, row, top)
  api.nvim_win_call(winid, function()
    fn.winrestview({ lnum = row, topline = top, col = 0 })
  end)
end

local function view_offset(winid)
  local view = api.nvim_win_call(winid, fn.winsaveview)
  return view.lnum - view.topline
end

function cases.row_engine_narrowest_window_and_ready_views()
  local bufnr = caller_buffer()
  local wide, narrow = fixture_window(bufnr, 40, 0), fixture_window(bufnr, 20, 8)
  vim.wo[narrow].signcolumn = "yes"
  local hints, events = {}, {}
  local engine = table_engine({
    padding = 2,
    on_cursor = function(id, ctx)
      events[#events + 1] = { id = id, winid = ctx.winid, item = ctx.item }
    end,
  }, function(ctx)
    return ctx.width < 20 and 2 or 0
  end)
  local wide_ctx = display_context(bufnr, wide, function(fragments)
    hints[wide] = fragments
  end)
  local narrow_ctx = display_context(bufnr, narrow, function(fragments)
    hints[narrow] = fragments
  end)
  local rows = {}
  for i = 1, 24 do
    rows[i] = fixture_row(tostring(i), "行 " .. i, i)
  end
  engine:attach(wide_ctx)
  engine:attach(narrow_ctx)
  engine:render(rows)
  drain_row_engine(engine)
  expect(14, engine.effective_width, "minimum text width excludes sign column and both paddings")
  expect(
    { { "+2 cols", "DevonDim" } },
    hints[wide],
    "wide participant receives shared hidden columns"
  )
  expect(hints[wide], hints[narrow], "narrow participant receives its own binding contribution")

  api.nvim_set_current_win(wide)
  fixture_view(wide, 10, 7)
  fixture_view(narrow, 14, 10)
  drain_row_engine(engine)
  local offsets = { view_offset(wide), view_offset(narrow) }
  expect({ 3, 4 }, offsets, "fixture starts with independent offsets")
  local tick = api.nvim_buf_get_changedtick(bufnr)
  api.nvim_set_current_win(narrow)
  drain_row_engine(engine)
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "focus change does not write shared text")
  api.nvim_set_current_win(wide)
  drain_row_engine(engine)
  events = {}

  engine:render(vim.list_extend({ unpack(rows, 3) }, { rows[1], rows[2] }))
  api.nvim_set_current_win(narrow)
  drain_row_engine(engine)
  expect("9", engine:current_id(wide), "wide window follows its own item after reorder")
  expect("13", engine:current_id(narrow), "narrow window follows its own item after reorder")
  expect(
    offsets,
    { view_offset(wide), view_offset(narrow) },
    "reorder preserves both relative offsets"
  )
  expect(
    { { id = "13", winid = narrow, item = 13 } },
    events,
    "reorder and focus coalesce to the active cursor"
  )

  for _, state in ipairs({ "loading", "error", "ready" }) do
    engine:set_state(state)
    drain_row_engine(engine)
  end
  expect("9", engine:current_id(wide), "wide ready cursor returns after consecutive overlays")
  expect("13", engine:current_id(narrow), "narrow ready cursor returns after consecutive overlays")
  expect(
    offsets,
    { view_offset(wide), view_offset(narrow) },
    "overlays preserve both original ready offsets"
  )

  local token = buf.record(bufnr).writer_token
  api.nvim_win_close(narrow, true)
  engine:detach(narrow_ctx)
  drain_row_engine(engine)
  expect(36, engine.effective_width, "closing the narrow participant widens the remaining content")
  expect({}, hints, "both stale hidden-column contributions were withdrawn")
  assert(
    rawequal(token, buf.record(bufnr).writer_token),
    "out-of-order detach keeps the remaining writer"
  )
  engine:destroy()
end

function cases.row_engine_tree_accepts_hidden_descendants()
  local bufnr = caller_buffer()
  local engine = render._new_row_engine({
    kind = "tree",
    build_doc = function(dataset)
      local doc = { lines = {} }
      local function append(nodes)
        for _, node in ipairs(nodes) do
          doc.lines[#doc.lines + 1] = devon.text.compile({ node.label }, { id = node.id })
          if dataset.expanded_by_id[node.id] and node.children then
            append(node.children)
          end
        end
      end
      append(dataset.ordered_inputs)
      return doc
    end,
  })
  local calls = {}
  engine:_on_model_change(function()
    calls[#calls + 1] = { engine:_membership("child") }
  end)
  local child = { id = "child", label = "界" }
  local root = { id = "root", label = "Parent", expanded = true, children = { child } }
  engine:render({ root })
  engine:_set_expanded("root", false)
  expect(
    { { true, true }, { true, false } },
    calls,
    "expansion updates tree membership before mount"
  )
  expect_error("duplicate descendant of a collapsed node", function()
    engine:render({ { id = "root", label = "other", children = { child, child } } })
  end, "duplicate")
  expect(2, #calls, "duplicate descendant rejects the entire dataset")
  expect("Parent", engine:get("root").label, "accepted root is preserved on rejection")

  root.label = "Updated parent"
  engine:render({ root })
  expect(
    { true, false },
    { engine:_membership("child") },
    "previous expand state overrides later seeds"
  )
  local winid = api.nvim_get_current_win()
  api.nvim_win_set_buf(winid, bufnr)
  engine:attach(display_context(bufnr, winid))
  drain_row_engine(engine)
  expect({ "Updated parent" }, lines(bufnr), "first visible paint respects accepted collapse")
  engine:_set_expanded("root", true)
  drain_row_engine(engine)
  assert(engine:select_by_id("child"), "expanded child can be selected")
  engine:_set_expanded("root", false)
  drain_row_engine(engine)
  expect(
    "root",
    engine:current_id(),
    "collapsing a selected child falls back to its visible ancestor"
  )
  engine:destroy()
  expect({ false, false }, calls[#calls], "destroy synchronously notifies model listeners")
end

function cases.row_engine_raw_mount_restores_only_its_own_window()
  local first, second = caller_buffer({ "first" }), caller_buffer({ "second", "prior view" })
  local left, right = fixture_window(first, 30, 0), fixture_window(second, 30, 8)
  fixture_view(right, 2, 1)
  local owners, hints = {}, {}
  local engine = table_engine(nil, function()
    return 1
  end, function(winid, _, owner)
    owners[winid] = owner
    return function(fragments)
      hints[winid] = fragments
    end
  end)
  engine:mount(left)
  local scratch = api.nvim_win_get_buf(left)
  local token = buf.record(scratch).writer_token
  engine:mount(right)
  engine:render({ fixture_row("one", "shared row") })
  drain_row_engine(engine)
  expect(scratch, api.nvim_win_get_buf(right), "raw participants share the scratch")
  assert(
    owners[left] and owners[right] and not rawequal(owners[left], owners[right]),
    "raw chrome owners are per attachment"
  )
  assert(
    rawequal(token, buf.record(scratch).writer_token),
    "raw participants reuse the exact writer"
  )
  expect({ { "+1 cols", "DevonDim" } }, hints[left], "raw chrome adapter receives the contribution")
  local successor = caller_buffer({ "successor" })
  api.nvim_win_set_buf(left, successor)
  assert(
    vim.wait(2000, function()
      return hints[left] == nil
    end, 1),
    "raw buffer redirect should withdraw its chrome contribution"
  )
  assert(
    rawequal(token, buf.record(scratch).writer_token),
    "redirect keeps the other raw writer live"
  )

  engine:detach()
  expect(successor, api.nvim_win_get_buf(left), "stale raw mount leaves the successor displayed")
  expect(second, api.nvim_win_get_buf(right), "raw detach restores the previous buffer")
  expect({ 2, 0 }, api.nvim_win_get_cursor(right), "raw detach restores its previous view")
  expect({}, hints, "raw detach clears its remaining chrome contribution")
  expect(nil, buf.record(scratch).writer_token, "last raw detach releases the writer")
  engine:destroy()
  expect(false, api.nvim_buf_is_valid(scratch), "destroy deletes the widget's own scratch")
  assert(api.nvim_buf_is_valid(second), "destroy leaves caller-owned buffers intact")
end

function cases.coalesced_triggers_and_batches()
  local runs = 0
  local coalesced = guard.coalesce(function()
    runs = runs + 1
  end)
  local function expect_runs(count, label)
    assert(
      vim.wait(2000, function()
        return runs >= count
      end, 1),
      label .. " did not run"
    )
    scheduled_checkpoint()
    expect(count, runs, label)
  end

  coalesced.trigger()
  coalesced.trigger()
  coalesced.trigger()
  expect(0, runs, "coalesced triggers defer")
  expect_runs(1, "several triggers in one tick run once")

  coalesced.trigger()
  coalesced.cancel()
  scheduled_checkpoint()
  expect(1, runs, "cancel discards the queued run")

  coalesced.flush()
  expect(1, runs, "flush without pending work does nothing")
  coalesced.trigger()
  coalesced.trigger()
  coalesced.flush()
  expect(2, runs, "flush runs pending work immediately")
  scheduled_checkpoint()
  expect(2, runs, "flush consumes the queued run")

  coalesced.batch(function()
    coalesced.trigger()
    coalesced.batch(function()
      coalesced.trigger()
      coalesced.flush()
    end)
    coalesced.flush()
    scheduled_checkpoint()
    expect(2, runs, "nested batch defers triggers and flush even as the loop runs")
  end)
  expect(2, runs, "ending the outer batch leaves work scheduled")
  expect_runs(3, "batched triggers coalesce to one run")

  expect_error("batch work error", function()
    coalesced.batch(function()
      coalesced.trigger()
      error("injected batch failure")
    end)
  end, "injected batch failure")
  expect_runs(4, "pending work is released after the batch error")
  coalesced.trigger()
  expect_runs(5, "triggers still work after the batch error")
end

function cases.close_all_client_and_default()
  local destroyed = {}
  local function register(name, client, owned_scratch)
    local bufnr = owned_scratch and buf.create_scratch({ client = client })
      or caller_buffer({ name })
    local id
    id = guard.register_instance({
      client = client,
      owned_scratch = owned_scratch,
      destroy = function()
        destroyed[name] = (destroyed[name] or 0) + 1
        guard.unregister_instance(id)
        buf.destroy(bufnr)
      end,
    })
    return bufnr
  end

  local first = register("first", "matching", true)
  local second = register("second", "matching", true)
  local lent = register("lent", "matching", false)
  local other = register("other", "different", true)
  local external = register("external", "different", false)
  local unscoped = register("unscoped", nil, true)
  devon.close_all({ client = "matching" })
  expect(
    { first = 1, second = 1, lent = 1 },
    destroyed,
    "client close disposes every matching entry"
  )
  expect(false, api.nvim_buf_is_valid(first), "first matching scratch is deleted")
  expect(
    false,
    api.nvim_buf_is_valid(second),
    "second matching scratch is deleted despite registry mutation"
  )
  expect({ "lent" }, lines(lent), "matching non-owned buffer survives its disposal")
  expect(true, api.nvim_buf_is_valid(other), "other client's scratch is skipped")
  expect(true, api.nvim_buf_is_valid(unscoped), "unscoped scratch is skipped")

  devon.close_all()
  local expected = { first = 1, second = 1, lent = 1, other = 1, unscoped = 1 }
  expect(expected, destroyed, "default close disposes the remaining owned scratches")
  expect(false, api.nvim_buf_is_valid(other), "default close deletes other client's scratch")
  expect(false, api.nvim_buf_is_valid(unscoped), "default close deletes unscoped scratch")
  expect({ "external" }, lines(external), "default close skips non-owned entries")
  devon.close_all({ client = "matching" })
  devon.close_all()
  expect(expected, destroyed, "disposed entries are gone from the registry")

  devon.close_all({ client = "different" })
  expected.external = 1
  expect(expected, destroyed, "skipped entry remains available to its client")
  expect({ "external" }, lines(external), "client close preserves the external buffer")
end

function cases.schedule_from_a_real_fast_event()
  local sync = false
  guard.schedule(function()
    expect(false, vim.in_fast_event(), "ordinary schedule runs on the main loop")
    sync = true
  end)
  expect(true, sync, "ordinary schedule dispatches synchronously")

  local async_fast, delivered_fast, deferred, close_ok, close_err, schedule_ok, schedule_err
  local handle
  handle = assert(vim.uv.new_async(function()
    async_fast = vim.in_fast_event()
    close_ok, close_err = pcall(handle.close, handle)
    schedule_ok, schedule_err = pcall(guard.schedule, function()
      delivered_fast = vim.in_fast_event()
    end)
    deferred = delivered_fast == nil
  end))
  local ok, err = pcall(function()
    assert(handle:send())
    assert(
      vim.wait(2000, function()
        return delivered_fast ~= nil or schedule_ok == false
      end, 1),
      "fast event did not deliver"
    )
    assert(close_ok, close_err)
    assert(schedule_ok, schedule_err)
    expect(true, async_fast, "libuv async callback is a genuine fast event")
    expect(true, deferred, "guard schedule defers from a fast event")
    expect(false, delivered_fast, "guard schedule delivers outside the fast event")
  end)
  if not handle:is_closing() then
    pcall(handle.close, handle)
  end
  assert(ok, err)
end

function cases.delivery_probe()
  local probe = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/display_lifecycle.lua").probe()
  local b = api.nvim_create_buf(false, true)
  local start = probe.snapshot(b)
  local order = {}
  for _, id in ipairs({ "a", "b" }) do
    probe.request(id, {}, function()
      table.insert(order, id)
      api.nvim_buf_set_lines(b, 0, -1, false, { id })
    end)
  end
  probe.capture(function()
    for _, i in ipairs({ 2, 1, 1 }) do
      probe.requests[i].reply()
    end
  end)
  expect({ "b", "a", "a" }, order, "out-of-order and duplicate replies")
  expect(3, #probe.writes, "all writes recorded")
  local token = buf.attach(b, "lent_display", { ns = api.nvim_create_namespace("probe") })
  assert(rawequal(token, probe.snapshot(b).writer))
  buf.detach(b, {})
  assert(rawequal(token, probe.snapshot(b).writer))
  buf.detach(b, token)
  expect(start, probe.snapshot(b), "resource baseline restored")
  api.nvim_buf_delete(b, { force = true })
end

function cases.kv_rejects_invalid_document_inputs()
  local bad = string.char(255)
  for _, item in ipairs({
    { label = bad, value = "ok" },
    { label = "x", value = bad },
    { label = "x", value = { { "a", "bad name" } } },
    { label = "x", value = { { "a", false } } },
    { label = "x", value = { { "a", "DevonOk", priority = 65536 } } },
    { label = "x", value = { { string.char(195), "DevonOk" }, { string.char(169), "DevonInfo" } } },
    { label = "x", value = "ok", badge = { text = bad } },
    { label = "x", value = "ok", badge = { text = "[ok]", hl = "bad name" } },
  }) do
    for _, width in ipairs({ 0, 1, 50 }) do
      assert(not pcall(devon.kv.format, { item }, { width = width }), vim.inspect(item))
    end
  end
end

function cases.kv_preserves_highlight_snapshots()
  local groups = { "DevonInfo", "DevonOk" }
  local items = {
    {
      label = "rate",
      value = { { "0", groups } },
      badge = { text = "[ok]", hl = groups },
    },
  }
  local natural = devon.kv.format(items).lines[1]
  local clipped = devon.kv.format(items, { width = 1 }).lines[1]
  groups[1] = "DevonError"
  for _, span in ipairs({ natural.spans[1], natural.spans[2], clipped.spans[1] }) do
    expect({ "DevonInfo", "DevonOk" }, span.hl, "document owns its highlight lists")
  end
end

function cases.kv_widths()
  local format = devon.kv.format
  expect({ lines = {} }, format({}), "empty summary")
  local badge_cases = {
    { "[stale]", "S", "DevonStale" },
    { "[unknown]", "?", "DevonUnknown" },
    { "[est]", "E", "DevonEstimated" },
    { "[ok]", ">", "DevonInfo" },
    { "[down]", ">", "DevonError", "DevonError" },
  }
  for _, ambi in ipairs({ "single", "double" }) do
    vim.o.ambiwidth = ambi
    for _, case in ipairs(badge_cases) do
      local name, short, hl, override = unpack(case)
      local item = { { label = "额度", value = "8/10", badge = { text = name, hl = override } } }
      expect({ lines = { { text = "", spans = {} } } }, format(item, { width = 0 }), "zero width")
      for width = 1, #name do
        local token = width == #name and name or short
        expect(
          one_line(token, hl),
          format(item, { width = width, indent = 200 }),
          "badge only " .. name
        )
      end
      local line = format(item, { indent = 2 }).lines[1]
      local prefix = "  额度: 8/10 "
      expect(prefix .. name, line.text, "natural summary")
      expect({ { #prefix, #line.text, hl = hl } }, line.spans, "semantic badge")
    end
    local data = {
      {
        label = "界\t·",
        value = { { "e", "DevonInfo" }, { "́值", "DevonOk" }, "\r", "\n尾\1" },
        badge = { text = "[est]" },
      },
      { label = "quota", value = { { fn.nr2char(0xe123), "DevonAccent" }, " value" } },
    }
    fn.setcellwidths({ { 0xe123, 0xe123, 2 } })
    local first = format(data).lines[1]
    expect("界 ·: é值 尾  [est]", first.text, "normalized label, styled value and badge")
    local expected = { { "e", "DevonInfo" }, { "́值", "DevonOk" }, { "[est]", "DevonEstimated" } }
    expect(#expected, #first.spans, "visible styles")
    for i, span in ipairs(first.spans) do
      expect(expected[i], { first.text:sub(span[1] + 1, span[2]), span.hl }, "UTF-8 byte span")
    end
    for width = 0, 40 do
      local result = format(data, { width = width, indent = 2 })
      expect(2, #result.lines, "one line per item")
      for _, line in ipairs(result.lines) do
        assert(fn.strdisplaywidth(line.text) <= width, line.text)
        assert(not line.text:find("[%c]"))
        assert(not line.text:find("e>"), "combining character lost at truncation")
        for _, span in ipairs(line.spans) do
          assert(span[1] >= 0 and span[2] > span[1] and span[2] <= #line.text)
          for _, offset in ipairs({ span[1], span[2] }) do
            local byte = line.text:byte(offset + 1)
            assert(not byte or byte < 128 or byte >= 192, "split UTF-8 sequence")
          end
        end
      end
    end
    fn.setcellwidths({})
  end
  for _, invalid in ipairs({
    { label = "a", value = 1 },
    { label = "b", value = "x", badge = { text = "" } },
    { label = "c", value = "x", badge = { text = "[ok]", hl = {} } },
    { label = "d", value = { 1 }, badge = { text = "[ok]" } },
  }) do
    assert(not pcall(format, { invalid }))
  end
  for _, opts in ipairs({ { width = -1 }, { indent = 1.5 } }) do
    assert(not pcall(format, {}, opts))
  end
end

if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
  devon = require("devon")
  buf, render, guard = devon.buf, devon.render, devon.guard
  assert(cases[arg[1]], "unknown contract case " .. arg[1])()
  return
end

local script = fn.fnamemodify(arg[0], ":p")
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  -- A fresh process gives refusal cases real zero-theme baselines.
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
