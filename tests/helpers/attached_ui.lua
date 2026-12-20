-- Own a fresh embedded editor per scenario. Keep transport and teardown out of the plugin.
local uv = vim.uv
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
-- ext_linegrid sends deltas, including run lengths and overlapping scrolls.
-- Keep the complete single grid so a disappearance is observable at every flush.
local function track_grid(on_frame)
  local rows, width, height = {}, 0, 0
  local function clear()
    for row = 1, height do
      rows[row] = {}
      for col = 1, width do
        rows[row][col] = " "
      end
    end
  end
  return function(name, args)
    if name == "flush" then
      local lines = {}
      for row, cells in ipairs(rows) do
        lines[row] = table.concat(cells)
      end
      on_frame(lines)
    elseif args[1] == 1 then
      if name == "grid_resize" then
        width, height = args[2], args[3]
        clear()
      elseif name == "grid_clear" then
        clear()
      elseif name == "grid_line" then
        local line, col = rows[args[2] + 1], args[3]
        for _, cell in ipairs(args[4]) do
          for _ = 1, cell[3] or 1 do
            col = col + 1
            line[col] = cell[1]
          end
        end
      elseif name == "grid_scroll" then
        local _, top, bottom, left, right, dy, dx = unpack(args)
        local old = vim.deepcopy(rows)
        for row = top + 1, bottom do
          for col = left + 1, right do
            local y, x = row + dy, col + dx
            rows[row][col] = y > top and y <= bottom and x > left and x <= right and old[y][x]
              or " "
          end
        end
      end
    end
  end
end

local function run(scenario, opts)
  opts = opts or {}
  local bin = vim.fn.exepath(vim.env.NVIM_BIN or vim.v.progpath)
  assert(bin ~= "", "Neovim executable unavailable (NVIM_BIN)")

  local stdin, stdout, stderr = uv.new_pipe(false), uv.new_pipe(false), uv.new_pipe(false)
  local unpacker = vim.mpack.Unpacker()
  local responses = {}
  local serial, flushes, output_bytes = 0, 0, 0
  local exited, transport_error, marker_flush, version
  local stdout_closed, stderr_closed = false, false
  local error_tail = ""
  local marker = opts.marker
  local track = opts.on_frame and track_grid(opts.on_frame)

  local function now()
    return uv.hrtime() / 1e6
  end

  local deadline = now() + 20000

  local function step_deadline()
    return math.min(deadline, now() + (opts.timeout or 3000))
  end

  local function receive(chunk)
    local offset = 1
    while offset <= #chunk do
      local packet
      packet, offset = unpacker(chunk, offset)
      if packet == nil then
        break -- The unpacker retains the partial frame for the next read.
      elseif packet[1] == 1 then
        responses[packet[2]] = packet
      elseif packet[1] == 2 and packet[2] == "redraw" then
        for _, event in ipairs(packet[3]) do
          if track then
            for i = 2, #event do
              track(event[1], event[i])
            end
          end
          if event[1] == "flush" then
            flushes = flushes + 1
          elseif event[1] == "grid_line" and marker and not marker_flush then
            for i = 2, #event do
              local cells = {}
              for _, cell in ipairs(event[i][4]) do
                cells[#cells + 1] = cell[1]
              end
              if table.concat(cells):find(marker, 1, true) then
                marker_flush = flushes + 1
              end
            end
          end
        end
      end
    end
  end

  local child_log = vim.fn.tempname()
  local child_env = {}
  local env = vim.fn.environ()
  env.NVIM_LOG_FILE = child_log
  for key, value in pairs(env) do
    child_env[#child_env + 1] = key .. "=" .. value
  end
  local child, spawn_error = uv.spawn(bin, {
    args = { "--embed", "-u", "NONE", "-i", "NONE", "--noplugin", "-n", "--cmd", "set rtp^=." },
    cwd = root,
    env = child_env,
    stdio = { stdin, stdout, stderr },
  }, function(code, signal)
    exited = { code, signal }
  end)

  local function write(packet)
    assert(stdin:write(vim.mpack.encode(packet), function(err)
      transport_error = transport_error or err
    end))
  end

  local function await(label, ready, limit)
    local ms = math.max(1, math.ceil(limit - now()))
    local ok = vim.wait(ms, function()
      return ready() or transport_error ~= nil or exited ~= nil
    end, 5)
    assert(not transport_error, label .. " transport failed: " .. tostring(transport_error))
    assert(not exited, label .. " interrupted by child exit: " .. vim.inspect(exited))
    assert(ok, "timed out waiting for " .. label)
  end

  local function rpc(method, ...)
    serial = serial + 1
    write({ 0, serial, method, { ... } })
    await(method, function()
      return responses[serial] ~= nil
    end, step_deadline())
    local response = responses[serial]
    responses[serial] = nil
    assert(response[3] == vim.NIL, method .. " failed: " .. vim.inspect(response[3]))
    return response[4]
  end

  local function exec(code, ...)
    return rpc("nvim_exec_lua", code, { ... })
  end

  local function eventually(label, code, ...)
    local limit = step_deadline()
    local actual
    repeat
      local ready
      ready, actual = unpack(exec(code, ...))
      -- A nil array element arrives over RPC as the truthy vim.NIL.
      if ready and ready ~= vim.NIL then
        return
      end
      vim.wait(10, function()
        return exited ~= nil or transport_error ~= nil
      end, 5)
    until now() >= limit
    error("timed out waiting for " .. label .. "\nLast state: " .. vim.inspect(actual))
  end

  local function input(keys)
    assert(rpc("nvim_input", keys) == #keys, "child did not accept input " .. keys)
  end

  local function start()
    assert(child, "failed to start embedded Neovim: " .. tostring(spawn_error))
    stdout:read_start(function(err, chunk)
      transport_error = transport_error or err
      if chunk then
        output_bytes = output_bytes + #chunk
        local ok, decode_error = pcall(receive, chunk)
        if not ok then
          transport_error = "invalid MessagePack: " .. tostring(decode_error)
        end
      else
        stdout_closed = true
      end
    end)
    stderr:read_start(function(err, chunk)
      transport_error = transport_error or err
      if chunk then
        error_tail = (error_tail .. chunk):sub(-4096)
      else
        stderr_closed = true
      end
    end)

    rpc("nvim_ui_attach", opts.width or 120, opts.height or 40, { rgb = true, ext_linegrid = true })
    await("initial redraw flush", function()
      return flushes > 0
    end, step_deadline())

    version = exec("return tostring(vim.version())")
    scenario({
      exec = exec,
      rpc = rpc,
      input = input,
      eventually = eventually,
      resize = function(cols, rows)
        rpc("nvim_ui_try_resize", cols, rows)
      end,
      flushes = function()
        return flushes
      end,
      await = function(label, predicate)
        await(label, predicate, step_deadline())
      end,
      wait_marker = function()
        assert(marker, "expected a marker")
        await("RPC grid marker " .. marker, function()
          return marker_flush ~= nil and flushes >= marker_flush
        end, step_deadline())
      end,
    })
  end

  local function wait_for_exit(ms)
    return vim.wait(ms, function()
      return exited ~= nil
    end, 5)
  end

  local ok, failure = xpcall(start, debug.traceback)
  if child and not exited then
    pcall(write, { 2, "nvim_command", { "qa!" } })
    if not wait_for_exit(ok and 2000 or 250) then
      if ok then
        ok, failure = false, "child did not exit after qa!"
      end
      child:kill("sigterm")
      if not wait_for_exit(500) then
        child:kill("sigkill")
        if not wait_for_exit(2000) then
          failure = failure .. "\nTimed out reaping embedded Neovim after SIGKILL"
        end
      end
    end
  end
  if exited then
    vim.wait(250, function()
      return stdout_closed and stderr_closed
    end, 5)
  end
  for _, handle in ipairs({ stdin, stdout, stderr, child }) do
    handle:close()
  end
  uv.fs_unlink(child_log)
  if ok and (not vim.deep_equal(exited, { 0, 0 }) or error_tail ~= "" or transport_error) then
    ok, failure = false, "unexpected child shutdown: " .. tostring(transport_error or error_tail)
  end
  if not ok then
    error(
      ("attached UI failed (Neovim %s, %d stdout bytes, %d redraw flushes, exit %s)\n%s\n%s"):format(
        version or "unknown",
        output_bytes,
        flushes,
        vim.inspect(exited),
        failure,
        error_tail
      ),
      0
    )
  end
  return version, flushes
end
return { run = run }
