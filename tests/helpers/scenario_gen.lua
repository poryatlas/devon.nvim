-- Offline deterministic fixture generator for native real-world scenarios.
-- Zero third-party dependencies, zero network/subprocess I/O, no global RNG mutation.

local M = {}

---@class DevonScenarioProfile
---@field c_lines integer
---@field lua_lines integer
---@field diff_lines integer
---@field tree_nodes integer
---@field tree_depth integer
---@field commits integer
---@field log_lines integer

---@type table<"ci" | "stress", DevonScenarioProfile>
M.profiles = {
  ci = {
    c_lines = 1500,
    lua_lines = 800,
    diff_lines = 600,
    tree_nodes = 600,
    tree_depth = 16,
    commits = 1000,
    log_lines = 4000,
  },
  stress = {
    c_lines = 8000,
    lua_lines = 3000,
    diff_lines = 2500,
    tree_nodes = 3000,
    tree_depth = 20,
    commits = 8000,
    log_lines = 30000,
  },
}

local TELEMETRY_HLS = {
  "DevonOk",
  "DevonInfo",
  "DevonWarn",
  "DevonError",
  "DevonMuted",
}

local TREE_SEGMENTS = {
  "core",
  "render",
  "buffer",
  "模块_核心",
  "adapter",
  "layout",
  "界面_视图",
  "pipeline",
  "telemetry",
  "codec",
}

local COMMIT_PREFIXES = {
  "perf:",
  "fix(ui):",
  "feat:",
  "refactor:",
  "docs:",
  "test:",
  "fix(ui):",
  "perf:",
}

local COMMIT_SUBJECTS = {
  "reduce incremental redraw overhead for wide tables",
  "优化窄屏渲染路径与引导线裁剪 ±1 格",
  "keep cursor anchored on stable node id #42",
  "修复流式日志半行缓冲截断 → 保持顺序",
  "tighten ANSI CSI parser bounds on partial chunks",
  "调整树形遥测列对齐与双编码徽章",
  "avoid redundant extmark writes during noop pass",
  "改进预览防抖与请求令牌隔离",
}

local COMMIT_AUTHORS = {
  "Lin Wei",
  "Alex Rivera",
  "Mina Chen",
  "张明",
  "Samira Patel",
  "Kenji Sato",
  "李华",
  "Jordan Kim",
}

local REF_SPECS = {
  [1] = { text = "HEAD -> main", hl = "DevonAccent" },
  [2] = { text = "origin/main", hl = "DevonInfo" },
  [10] = { text = "v0.2.0", hl = "DevonOk" },
  [25] = { text = "feat/perf", hl = "DevonWarn" },
}

local DIFF_PATHS = {
  "src/core/engine_%02d.c",
  "lua/mod/panel_%02d.lua",
  "docs/模块_核心_%02d.md",
  "src/net/codec_%02d.c",
}

local LOG_LEVELS = {
  { code = "\27[32m", label = "INFO", note = "状态正常" },
  { code = "\27[1;33m", label = "WARN", note = "重试警告" },
  { code = "\27[36m", label = "DEBUG", note = "模块_流式" },
  { code = "\27[31m", label = "ERR ", note = "异常恢复" },
}

---Deterministic 32-bit mixing hash (pure arithmetic, Lua 5.1/LuaJIT safe).
---@param n integer
---@return integer
local function hash32(n)
  local x = ((n % 268435456) * 1664525 + 1013904223) % 268435456
  x = (x * 65599 + 17) % 268435456
  return x
end

---Deterministic positive integer hash for strings (exact within IEEE 754 53-bit ints).
---@param s string
---@return integer
local function hash_str(s)
  local h = 5381
  for i = 1, #s do
    h = (h * 65599 + string.byte(s, i)) % 268435456
  end
  return h
end

---@param n any
---@param label string
local function assert_pos_int(n, label)
  assert(
    type(n) == "number" and n >= 1 and n % 1 == 0,
    string.format("%s must be a positive integer, got %s", label, tostring(n))
  )
end

---@param bytes integer
---@return string
local function format_size(bytes)
  if bytes >= 1048576 then
    return string.format("%.1fM", bytes / 1048576)
  elseif bytes >= 1024 then
    return string.format("%.1fK", bytes / 1024)
  end
  return string.format("%dB", bytes)
end

---@param seed integer
---@return table<string, DevonCellSpec>
local function make_telemetry(seed)
  local h = hash32(seed)
  local latency_ms = (h % 950) + 1
  local hl = TELEMETRY_HLS[(h % #TELEMETRY_HLS) + 1]
  local size_bytes = ((hash32(seed + 7919) % 4096) + 1) * 128
  return {
    latency = {
      text = string.format("%dms", latency_ms),
      hl = hl,
      align = "right",
    },
    size = {
      text = format_size(size_bytes),
      align = "right",
    },
  }
end

---@param name? string
---@return "ci" | "stress", DevonScenarioProfile
function M.resolve_profile(name)
  local resolved = name
  if resolved == nil then
    resolved = vim.env.DEVON_PROFILE or "ci"
  end
  assert(
    resolved == "ci" or resolved == "stress",
    string.format("invalid scenario profile %q (expected 'ci' or 'stress')", tostring(resolved))
  )
  return resolved, vim.deepcopy(M.profiles[resolved])
end

---@param target_lines integer
---@return string[]
function M.c_source(target_lines)
  assert_pos_int(target_lines, "target_lines")
  local lines = {
    "/* Deterministic C fixture for built-in Tree-sitter highlighting and folding. */",
    "#include <stddef.h>",
    "#include <stdint.h>",
    "#include <string.h>",
    "",
    "#define DEVON_MAX_SLOTS 64",
    "#define DEVON_MASK_LOW 0xFFu",
    "",
    "typedef enum devon_state {",
    "  DEVON_STATE_IDLE = 0,",
    "  DEVON_STATE_READY = 1,",
    "  DEVON_STATE_BUSY = 2,",
    "  DEVON_STATE_ERROR = 3",
    "} devon_state_t;",
    "",
    "typedef struct devon_slot {",
    "  uint32_t id;",
    "  uint32_t flags;",
    "  size_t length;",
    "  devon_state_t state;",
    "} devon_slot_t;",
    "",
    "typedef struct devon_ctx {",
    "  devon_slot_t slots[DEVON_MAX_SLOTS];",
    "  size_t count;",
    "  uint32_t generation;",
    "} devon_ctx_t;",
    "",
  }

  local fn_idx = 0
  while #lines + 26 <= target_lines do
    fn_idx = fn_idx + 1
    local block = {
      string.format("/* Stage %04d: 模块_核心 pipeline transform */", fn_idx),
      string.format(
        "static int devon_stage_%04d_process(devon_ctx_t *ctx, const uint8_t *buf, size_t len) {",
        fn_idx
      ),
      "  int acc = 0;",
      "  size_t i = 0;",
      "  if (ctx == NULL || buf == NULL) {",
      "    return -1;",
      "  }",
      "  for (i = 0; i < len && i < DEVON_MAX_SLOTS; ++i) {",
      "    uint32_t v = (uint32_t)(buf[i] & DEVON_MASK_LOW);",
      "    switch (v & 3u) {",
      "      case 0:",
      string.format("        acc += (int)(v + %du);", fn_idx % 17),
      "        break;",
      "      case 1:",
      "        if (ctx->slots[i].state == DEVON_STATE_READY) {",
      "          acc ^= (int)(v << 1);",
      "        } else {",
      "          acc += (int)v;",
      "        }",
      "        break;",
      "      default:",
      "        acc += (int)(v & 0x0Fu);",
      "        break;",
      "    }",
      "  }",
      "  return acc;",
      "}",
      "",
    }
    if #lines + #block <= target_lines then
      vim.list_extend(lines, block)
    else
      break
    end
  end

  local remaining = target_lines - #lines
  if remaining == 1 then
    lines[#lines + 1] = "/* EOF sentinel */"
  elseif remaining == 2 then
    lines[#lines + 1] = "/* EOF sentinel */"
    lines[#lines + 1] = "typedef int devon_eof_t;"
  elseif remaining == 3 then
    lines[#lines + 1] = "int devon_pipeline_tail(void) {"
    lines[#lines + 1] = "  return 0;"
    lines[#lines + 1] = "}"
  elseif remaining >= 4 then
    lines[#lines + 1] = "int devon_pipeline_tail(int seed) {"
    lines[#lines + 1] = "  int acc = seed;"
    for k = 1, remaining - 4 do
      lines[#lines + 1] = string.format("  acc += %d;", k % 31)
    end
    lines[#lines + 1] = "  return acc;"
    lines[#lines + 1] = "}"
  end

  return lines
end

---@param target_lines integer
---@return string[]
function M.lua_source(target_lines)
  assert_pos_int(target_lines, "target_lines")
  local lines = {
    "-- Deterministic Lua fixture for built-in Tree-sitter highlighting and folding.",
    "local M = {}",
    "",
    "local DEFAULT_LIMIT = 64",
    "local MODES = {",
    '  ready = "ready",',
    '  loading = "loading",',
    '  error = "error",',
    "}",
    "",
  }

  -- Reserve 1 line for trailing `return M`.
  local limit = target_lines - 1
  if limit < #lines then
    local out = {}
    for i = 1, limit do
      out[i] = lines[i]
    end
    if target_lines >= 1 then
      out[target_lines] = "return M"
    end
    return out
  end

  local fn_idx = 0
  while #lines + 18 <= limit do
    fn_idx = fn_idx + 1
    local block = {
      string.format("-- Stage %04d: 模块_调度 transform step", fn_idx),
      string.format("local function process_stage_%04d(state, items)", fn_idx),
      "  local total = 0",
      "  local cfg = { limit = DEFAULT_LIMIT, mode = MODES.ready }",
      "  if not state or #items == 0 then",
      "    return total, MODES.error",
      "  end",
      "  for i = 1, math.min(#items, cfg.limit) do",
      "    local value = items[i]",
      "    if value % 2 == 0 then",
      string.format("      total = total + value + %d", fn_idx % 13),
      "    elseif value > 0 then",
      "      total = total + value * 2",
      "    else",
      "      total = total + 1",
      "    end",
      "  end",
      "  return total, cfg.mode",
      "end",
      string.format("M.stage_%04d = process_stage_%04d", fn_idx, fn_idx),
      "",
    }
    if #lines + #block <= limit then
      vim.list_extend(lines, block)
    else
      break
    end
  end

  local remaining = limit - #lines
  if remaining == 1 then
    lines[#lines + 1] = "-- EOF sentinel"
  elseif remaining == 2 then
    lines[#lines + 1] = "M.meta = {"
    lines[#lines + 1] = "}"
  elseif remaining >= 3 then
    lines[#lines + 1] = "M.meta = {"
    for k = 1, remaining - 2 do
      lines[#lines + 1] = string.format("  item_%03d = %d,", k, k * 3)
    end
    lines[#lines + 1] = "}"
  end

  lines[#lines + 1] = "return M"
  return lines
end

---@param path_idx integer
---@param hunk_idx integer
---@param body_count integer
---@return string[]
local function build_diff_hunk(path_idx, hunk_idx, body_count)
  local lines = {}
  local old_count = 0
  local new_count = 0
  local body = {}
  for j = 1, body_count do
    local mod = j % 4
    if mod == 1 then
      old_count = old_count + 1
      new_count = new_count + 1
      body[j] = string.format("   local line_%03d = state.count + %d -- context", j, hunk_idx)
    elseif mod == 2 then
      old_count = old_count + 1
      body[j] = string.format("-  local old_%03d = compute_legacy(%d)", j, path_idx + j)
    elseif mod == 3 then
      new_count = new_count + 1
      body[j] = string.format("+  local new_%03d = compute_fast(%d) -- 模块_核心 优化", j, j)
    else
      old_count = old_count + 1
      new_count = new_count + 1
      body[j] = string.format("   return verify_slot(%d, line_%03d)", hunk_idx, math.max(1, j - 3))
    end
  end
  local old_start = 1 + (hunk_idx - 1) * 16
  local new_start = 1 + (hunk_idx - 1) * 18
  lines[1] = string.format(
    "@@ -%d,%d +%d,%d @@ devon_stage_%04d",
    old_start,
    old_count,
    new_start,
    new_count,
    path_idx * 10 + hunk_idx
  )
  vim.list_extend(lines, body)
  return lines
end

---@param target_lines integer
---@return string[]
function M.diff_source(target_lines)
  assert_pos_int(target_lines, "target_lines")
  local lines = {}
  local file_idx = 0

  while #lines < target_lines do
    file_idx = file_idx + 1
    local remaining = target_lines - #lines
    local path = string.format(DIFF_PATHS[((file_idx - 1) % #DIFF_PATHS) + 1], file_idx)

    if remaining < 6 then
      -- Fit exact line count with a single compact hunk header + body.
      local body_len = math.max(0, remaining - 1)
      vim.list_extend(lines, build_diff_hunk(file_idx, 1, body_len))
      break
    end

    local h1 = hash32(file_idx * 2 - 1) % 268435456
    local h2 = hash32(file_idx * 2) % 268435456
    vim.list_extend(lines, {
      string.format("diff --git a/%s b/%s", path, path),
      string.format("index %07x..%07x 100644", h1, h2),
      string.format("--- a/%s", path),
      string.format("+++ b/%s", path),
    })

    remaining = target_lines - #lines
    local hunk_idx = 0
    while remaining > 0 and hunk_idx < 2 do
      hunk_idx = hunk_idx + 1
      local body_len
      if remaining <= 13 then
        body_len = remaining - 1
        vim.list_extend(lines, build_diff_hunk(file_idx, hunk_idx, body_len))
        remaining = 0
        break
      elseif hunk_idx == 2 and remaining <= 20 then
        body_len = remaining - 1
        vim.list_extend(lines, build_diff_hunk(file_idx, hunk_idx, body_len))
        remaining = 0
        break
      else
        body_len = 12
        vim.list_extend(lines, build_diff_hunk(file_idx, hunk_idx, body_len))
        remaining = target_lines - #lines
      end
    end
  end

  return lines
end

---@class DevonTreeMeta
---@field deep_leaf_id string
---@field sample_ids string[]
---@field lazy_branch_ids string[]
---@field total_nodes integer
---@field max_depth integer

---@param opts { nodes: integer, depth: integer }
---@return DevonTreeNode[], DevonTreeMeta
function M.file_tree(opts)
  assert(type(opts) == "table", "file_tree opts must be a table")
  assert_pos_int(opts.nodes, "opts.nodes")
  assert(
    type(opts.depth) == "number" and opts.depth >= 0 and opts.depth % 1 == 0,
    "opts.depth must be a non-negative integer"
  )
  assert(
    opts.nodes >= opts.depth + 1,
    string.format("opts.nodes (%d) must be >= opts.depth + 1 (%d)", opts.nodes, opts.depth + 1)
  )

  local total = 0
  local max_depth = 0
  local seq = 0
  local sample_ids = {}
  local sample_seen = {}
  local lazy_branch_ids = {}
  local visible_candidates = {}

  local function record_depth(d)
    if d > max_depth then
      max_depth = d
    end
  end

  local function add_sample(id)
    if not sample_seen[id] then
      sample_seen[id] = true
      sample_ids[#sample_ids + 1] = id
    end
  end

  ---@param id string
  ---@param label string
  ---@param depth integer
  ---@param expanded? boolean
  ---@param extra? table
  ---@return DevonTreeNode
  local function make_node(id, label, depth, expanded, extra)
    seq = seq + 1
    total = total + 1
    record_depth(depth)
    local node = {
      id = id,
      label = label,
      columns = make_telemetry(seq),
    }
    if expanded ~= nil then
      node.expanded = expanded
    end
    if extra then
      for k, v in pairs(extra) do
        node[k] = v
      end
    end
    return node
  end

  -- 1. Build guaranteed deep chain reaching exact opts.depth with expanded=true.
  local deep_root = make_node("root/core", "模块_核心 (workspace)", 0, true, { children = {} })
  local roots = { deep_root }
  local deep_chain = { deep_root }
  local cur = deep_root
  local deep_leaf_id = deep_root.id
  add_sample(deep_root.id)

  for d = 1, opts.depth do
    local seg = TREE_SEGMENTS[((d - 1) % #TREE_SEGMENTS) + 1]
    local id = string.format("%s/d%02d_%s", cur.id, d, seg)
    local is_leaf = (d == opts.depth)
    local label
    if is_leaf then
      label = string.format("deep_leaf_%02d_长路径_模块核心_impl.c", d)
    elseif d % 3 == 0 then
      label = string.format("模块_核心_层级%02d_%s", d, seg)
    else
      label = string.format("layer_%02d_%s_component", d, seg)
    end
    local child = make_node(id, label, d, not is_leaf, is_leaf and nil or { children = {} })
    cur.children[#cur.children + 1] = child
    deep_chain[#deep_chain + 1] = child
    cur = child
    deep_leaf_id = id
    add_sample(id)
  end

  -- 2. Add at least 4 lazy branches attached along upper expanded nodes.
  local lazy_target = math.min(4, opts.nodes - total)
  for k = 1, lazy_target do
    local parent_idx = ((k - 1) % math.min(3, #deep_chain)) + 1
    local parent = deep_chain[parent_idx]
    local parent_depth = parent_idx - 1
    if not parent.children then
      parent.children = {}
    end
    if parent_depth + 1 <= opts.depth then
      local id = string.format("lazy/branch_%02d", k)
      local label = (k % 2 == 0) and string.format("延迟目录_%02d (lazy)", k)
        or string.format("lazy_pkg_%02d_remote_cache", k)
      local lazy_node = make_node(id, label, parent_depth + 1, false, {
        has_children = true,
        load_key = string.format("v1-branch-%02d", k),
      })
      parent.children[#parent.children + 1] = lazy_node
      lazy_branch_ids[#lazy_branch_ids + 1] = id
      add_sample(id)
    end
  end

  -- 3. Add extra expanded roots so the tree is genuinely multi-root.
  local extra_root_specs = {
    { id = "root/src", label = "src (engine_modules)" },
    { id = "root/ui", label = "模块_界面 (panels)" },
    { id = "root/tests", label = "tests (scenarios)" },
    { id = "root/docs", label = "docs/guides_长路径说明文档" },
  }
  local expandable = {}
  for _, spec in ipairs(extra_root_specs) do
    if total >= opts.nodes then
      break
    end
    local rnode = make_node(spec.id, spec.label, 0, true, { children = {} })
    roots[#roots + 1] = rnode
    expandable[#expandable + 1] = { node = rnode, depth = 0, visible = true }
    visible_candidates[#visible_candidates + 1] = rnode.id
  end
  for i = 1, math.max(1, #deep_chain - 1) do
    if deep_chain[i].children then
      expandable[#expandable + 1] = { node = deep_chain[i], depth = i - 1, visible = true }
    end
  end

  -- 4. Fill remaining budget deterministically up to opts.nodes without exceeding opts.depth.
  local cursor = 1
  local fill_idx = 0
  while total < opts.nodes do
    fill_idx = fill_idx + 1
    local entry = expandable[cursor]
    cursor = (cursor % #expandable) + 1
    local parent = entry.node
    local child_depth = entry.depth + 1

    if child_depth <= opts.depth then
      local can_be_dir = child_depth < opts.depth and (fill_idx % 5 == 0)
      local seg = TREE_SEGMENTS[(fill_idx % #TREE_SEGMENTS) + 1]
      local id = string.format("%s/n%04d", parent.id, fill_idx)
      local label
      if fill_idx % 7 == 0 then
        label = string.format("模块_核心_%04d_very_long_segment_path_%s.lua", fill_idx, seg)
      elseif fill_idx % 3 == 0 then
        label = string.format("%s_节点_%04d", seg, fill_idx)
      else
        label = string.format("%s_%04d.%s", seg, fill_idx, can_be_dir and "dir" or "c")
      end

      local expanded = can_be_dir and (child_depth <= 4 or fill_idx % 2 == 0) or nil
      local child =
        make_node(id, label, child_depth, expanded, can_be_dir and { children = {} } or nil)
      parent.children[#parent.children + 1] = child
      if entry.visible then
        visible_candidates[#visible_candidates + 1] = id
      end
      if can_be_dir then
        expandable[#expandable + 1] = {
          node = child,
          depth = child_depth,
          visible = entry.visible and (expanded == true),
        }
      end
    end
  end

  -- Guarantee at least 20 unique visible sample_ids (or all nodes if tree has < 20).
  for _, cid in ipairs(visible_candidates) do
    if #sample_ids >= 24 then
      break
    end
    add_sample(cid)
  end

  return roots,
    {
      deep_leaf_id = deep_leaf_id,
      sample_ids = sample_ids,
      lazy_branch_ids = lazy_branch_ids,
      total_nodes = total,
      max_depth = max_depth,
    }
end

---@param branch_id string
---@param generation? integer
---@return DevonTreeNode[]
function M.lazy_children(branch_id, generation)
  assert(type(branch_id) == "string" and branch_id ~= "", "branch_id must be a non-empty string")
  local gen = generation or 1
  local children = {}
  local seed_base = hash_str(branch_id)
  for i = 1, 4 do
    local id = string.format("%s/lazy_%d", branch_id, i)
    local label = (i % 2 == 0) and string.format("动态节点_%d_g%d", i, gen)
      or string.format("loaded_%d_g%d.lua", i, gen)
    children[i] = {
      id = id,
      label = label,
      columns = make_telemetry(seed_base + gen * 97 + i * 31),
    }
  end
  return children
end

---@param commit_id string
---@return string[]
function M.commit_diff(commit_id)
  assert(type(commit_id) == "string" and commit_id ~= "", "commit_id must be a non-empty string")
  local h = hash_str(commit_id)
  local path = string.format(DIFF_PATHS[(h % #DIFF_PATHS) + 1], (h % 32) + 1)
  local old_h = (h % 268435456)
  local new_h = (hash32(h % 65536) % 268435456)
  local start_line = (h % 200) + 1
  return {
    string.format("diff --git a/%s b/%s", path, path),
    string.format("index %07x..%07x 100644", old_h, new_h),
    string.format("--- a/%s", path),
    string.format("+++ b/%s", path),
    string.format("@@ -%d,3 +%d,4 @@ %s", start_line, start_line, commit_id),
    "   -- context before change",
    string.format("-  local old_val = %d", h % 1000),
    string.format("+  local new_val = %d -- 模块_核心 (%s)", (h % 1000) + 1, commit_id),
    "+  assert(new_val > 0)",
    "   return new_val",
  }
end

---@param idx integer
---@return string
local function format_commit_date(idx)
  -- Deterministic descending timestamps without relying on system clock.
  local total_mins = (idx - 1) * 37
  local days_back = math.floor(total_mins / 1440)
  local rem = total_mins % 1440
  local hh = 23 - math.floor(rem / 60)
  local mm = 59 - (rem % 60)
  local year = 2026
  local month = 12 - (math.floor(days_back / 28) % 12)
  local day = 25 - (days_back % 25)
  if day < 1 then
    day = 25
  end
  return string.format("%04d-%02d-%02d %02d:%02d", year, month, day, hh, mm)
end

---@param count integer
---@return DevonRowSpec[], table<string, string[]>
function M.commit_rows(count)
  assert_pos_int(count, "count")
  local rows = {}
  local diffs = {}
  for i = 1, count do
    local id = string.format("c%06d", i)
    local h = hash32(i)
    local hash = string.format("%08x", h)
    local prefix = COMMIT_PREFIXES[((i - 1) % #COMMIT_PREFIXES) + 1]
    local body = COMMIT_SUBJECTS[((i - 1) % #COMMIT_SUBJECTS) + 1]
    local author = COMMIT_AUTHORS[((i - 1) % #COMMIT_AUTHORS) + 1]
    local date = format_commit_date(i)
    local ref_cell = REF_SPECS[i]
    if not ref_cell and i % 50 == 0 then
      ref_cell = { text = string.format("tag:rc-%d", math.floor(i / 50)), hl = "DevonDim" }
    elseif not ref_cell then
      ref_cell = ""
    end
    local subject = string.format("%s %s [%04d]", prefix, body, i)
    rows[i] = {
      id = id,
      cells = {
        hash = { text = hash, hl = "DevonMuted" },
        refs = ref_cell,
        author = author,
        date = date,
        subject = subject,
      },
      data = {
        index = i,
        hash = hash,
        author = author,
        subject = subject,
      },
    }
    diffs[id] = M.commit_diff(id)
  end
  return rows, diffs
end

---@param target_lines integer
---@return string[]
function M.log_chunks(target_lines)
  assert_pos_int(target_lines, "target_lines")
  local raw_lines = {}
  for i = 1, target_lines do
    local lvl = LOG_LEVELS[((i - 1) % #LOG_LEVELS) + 1]
    local line
    if i % 10 == 0 then
      line = string.format(
        "progress 25%%\rprogress 70%%\r%s%s\27[0m [line-%05d] %s 同步完成\n",
        lvl.code,
        lvl.label,
        i,
        lvl.note
      )
    elseif i % 4 == 0 then
      line = string.format(
        "%s%s\27[0m [line-%05d] %s payload=%d\n",
        lvl.code,
        lvl.label,
        i,
        lvl.note,
        hash32(i) % 10000
      )
    else
      line = string.format(
        "%s%s\27[0m [line-%05d] worker=%02d step=%d\n",
        lvl.code,
        lvl.label,
        i,
        (i % 8) + 1,
        i * 3
      )
    end
    raw_lines[i] = line
  end

  -- Split raw stream on non-newline boundaries to exercise cross-chunk partial lines.
  local stream = table.concat(raw_lines)
  local total_len = #stream
  local chunks = {}
  local pos = 1
  local chunk_idx = 0
  local sizes = { 137, 251, 97, 313, 181 }
  while pos <= total_len do
    chunk_idx = chunk_idx + 1
    local size = sizes[((chunk_idx - 1) % #sizes) + 1]
    local stop = math.min(total_len, pos + size - 1)
    -- Nudge boundary off '\n' when not at EOF so chunks frequently end mid-line.
    if stop < total_len and string.byte(stream, stop) == 10 then
      stop = stop - 1
    end
    chunks[chunk_idx] = string.sub(stream, pos, stop)
    pos = stop + 1
  end

  return chunks
end

return M
