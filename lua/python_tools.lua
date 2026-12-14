-- Python type checkers and linters, chosen per project.
--
-- ty and Ruff cover every Python file: ty for type errors, completion, hover, navigation and
-- renames, Ruff for lint errors and their fixes. A project that configures other tools gets those
-- instead, the way the formatter switches to black in [tool.black] projects. Going up from the
-- file to the project root, the nearest folder that configures a type checker decides the type
-- checkers, and the nearest folder that configures a linter decides the linters:
--
--   type checkers  ty            ty.toml, [tool.ty]
--                  mypy          mypy.ini, .mypy.ini, [tool.mypy], [mypy] in setup.cfg
--                  pyright       pyrightconfig.json, [tool.pyright]
--                  basedpyright  [tool.basedpyright]
--                  pyrefly       pyrefly.toml, [tool.pyrefly]
--                  zuban         [tool.zuban]
--   linters        ruff          ruff.toml, .ruff.toml, [tool.ruff]
--                  flake8        .flake8, [tool.flake8], [flake8] in setup.cfg or tox.ini
--                  pylint        pylintrc, .pylintrc, pylintrc.toml, .pylintrc.toml, [tool.pylint],
--                                [pylint.*] in setup.cfg
--
-- When one folder configures several (mypy and pyright, Ruff and pylint), they all run. With none
-- configured, ty and Ruff run. ty stays attached everywhere for its language features; only its
-- type errors are switched off where another type checker takes over, unless that folder
-- configures ty as well.
--
-- Each tool runs from the project's environment: the nearest .venv above the file, then
-- $VIRTUAL_ENV, then PATH, with that environment activated. A configured tool that is installed
-- nowhere gets one warning and the default (ty or Ruff) takes its place; pyrightconfig.json falls
-- back to basedpyright first, which reads it too. pyright, basedpyright, pyrefly, zuban and Ruff run
-- as language servers with their completion, hover and navigation removed, so those come from ty
-- alone. mypy, flake8 and pylint have no language server: they check the file when it opens and
-- after each save, and one at a time per project, so a restored session doesn't start a dozen.
local M = {}

local WIN = vim.fn.has("win32") == 1
local BIN = WIN and "Scripts" or "bin"
local PATH_SEP = WIN and ";" or ":"

---@class PythonTool
---@field kind "checker"|"linter"
---@field exe string Executable name
---@field files? string[] Config files that select the tool
---@field pyproject? string pyproject.toml table that selects it, or any table below it
---@field ini? string[][] { file, section } pairs: an INI section that selects it
---@field fallback? string Tool to run instead when this one isn't installed

---@type table<string, PythonTool>
local TOOLS = {
  ty = { kind = "checker", exe = "ty", files = { "ty.toml" }, pyproject = "tool.ty" },
  mypy = { kind = "checker", exe = "mypy", files = { "mypy.ini", ".mypy.ini" }, pyproject = "tool.mypy", ini = { { "setup.cfg", "mypy" } } },
  pyright = { kind = "checker", exe = "pyright-langserver", files = { "pyrightconfig.json" }, pyproject = "tool.pyright", fallback = "basedpyright" },
  basedpyright = { kind = "checker", exe = "basedpyright-langserver", pyproject = "tool.basedpyright" },
  pyrefly = { kind = "checker", exe = "pyrefly", files = { "pyrefly.toml" }, pyproject = "tool.pyrefly" },
  zuban = { kind = "checker", exe = "zuban", pyproject = "tool.zuban" },
  ruff = { kind = "linter", exe = "ruff", files = { "ruff.toml", ".ruff.toml" }, pyproject = "tool.ruff" },
  flake8 = { kind = "linter", exe = "flake8", files = { ".flake8" }, pyproject = "tool.flake8", ini = { { "setup.cfg", "flake8" }, { "tox.ini", "flake8" } } },
  pylint = { kind = "linter", exe = "pylint", files = { "pylintrc", ".pylintrc", "pylintrc.toml", ".pylintrc.toml" }, pyproject = "tool.pylint", ini = { { "setup.cfg", "pylint" } } },
}

local KINDS = {
  checker = { order = { "ty", "mypy", "pyright", "basedpyright", "pyrefly", "zuban" }, default = "ty", label = "checks types" },
  linter = { order = { "ruff", "flake8", "pylint" }, default = "ruff", label = "lints" },
}

--- Root for a language server when no config picked it: ty's markers.
M.ROOT_MARKERS = { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile", ".venv", ".git" }

local header_cache = {} ---@type table<string, {key: string, headers: table<string, true>}>
local plan_cache = {} ---@type table<string, {at: number, plan: PythonToolPlan}>
local PLAN_TTL_MS = 2000

local function clear_plan_cache()
  plan_cache = {}
end

--- Section headers in a TOML or INI file ("tool.black", "mypy", "pylint.messages control"), or
--- nil when the file is missing. Cached until the file changes.
---@param path string
---@return table<string, true>?
function M.config_headers(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end
  local key = stat.mtime.sec .. "." .. stat.mtime.nsec .. ":" .. stat.size
  local cached = header_cache[path]
  if cached and cached.key == key then return cached.headers end
  local headers = {}
  local ok, lines = pcall(vim.fn.readfile, path)
  for _, line in ipairs(ok and lines or {}) do
    local header = line:match("^%s*%[%[?%s*([^%[%]]-)%s*%]")
    if header and header ~= "" then headers[header] = true end
  end
  header_cache[path] = { key = key, headers = headers }
  return headers
end

--- Whether the headers include section or a table below it ("tool.ruff" matches "tool.ruff.lint").
---@param headers table<string, true>?
---@param section string?
local function has_section(headers, section)
  if not (headers and section) then return false end
  if headers[section] then return true end
  local prefix = section .. "."
  for header in pairs(headers) do
    if header:sub(1, #prefix) == prefix then return true end
  end
  return false
end

---@param file string
---@return string?
local function project_root(file)
  local root = _G._project_root
  if root and vim.fs.relpath(root, file) then return root end
  return vim.fs.root(file, ".git")
end

---@param dir string
---@param tool PythonTool
---@param pyproject table<string, true>?
local function configures(dir, tool, pyproject)
  if has_section(pyproject, tool.pyproject) then return true end
  for _, name in ipairs(tool.files or {}) do
    if vim.uv.fs_stat(dir .. "/" .. name) then return true end
  end
  for _, entry in ipairs(tool.ini or {}) do
    if has_section(M.config_headers(dir .. "/" .. entry[1]), entry[2]) then return true end
  end
  return false
end

--- Tools of one kind that the nearest configuring folder sets up, and that folder.
---@param file string
---@param kind "checker"|"linter"
---@return string[] names, string? dir
local function find_configured(file, kind)
  local root = project_root(file)
  for dir in vim.fs.parents(file) do
    local pyproject = M.config_headers(dir .. "/pyproject.toml")
    local names = vim.tbl_filter(function(name) return configures(dir, TOOLS[name], pyproject) end, KINDS[kind].order)
    if #names > 0 then return names, dir end
    if dir == root then break end
  end
  return {}, nil
end

--- The nearest .venv at or above dir, else $VIRTUAL_ENV.
---@param dir string
---@return string?
local function find_venv(dir)
  for parent in vim.fs.parents(dir .. "/_") do
    if vim.uv.fs_stat(parent .. "/.venv/" .. BIN) then return parent .. "/.venv" end
  end
  return vim.env.VIRTUAL_ENV
end

--- Environment variables that activate venv for a child process.
---@param venv string?
---@return table<string, string>?
local function venv_env(venv)
  if not venv then return nil end
  return { VIRTUAL_ENV = venv, PATH = venv .. "/" .. BIN .. PATH_SEP .. (vim.env.PATH or "") }
end

--- Path of a tool's executable: from venv, else PATH.
---@param name string
---@param venv string?
---@return string?
local function executable(name, venv)
  local exe = TOOLS[name].exe
  if venv then
    local path = venv .. "/" .. BIN .. "/" .. exe
    if vim.fn.executable(path) == 1 then return path end
  end
  local path = vim.fn.exepath(exe)
  return path ~= "" and path or nil
end

local warned = {} ---@type table<string, true>

---@class PythonToolPlan
---@field venv string? Environment the tools run in
---@field checker string[] Type checkers for the file
---@field linter string[] Linters for the file
---@field dir table<string, string> Folder whose config picked each tool (absent for defaults)
---@field exe table<string, string> Executable of each tool (ty's is the global one)
---@field missing {name: string, dir: string}[] Configured tools that are installed nowhere

--- Which type checkers and linters run for a file, and from where.
---@param file string Absolute path
---@return PythonToolPlan
function M.plan(file)
  local file_dir = vim.fs.dirname(file)
  local now = vim.uv.now()
  local cached = plan_cache[file_dir]
  if cached and (now - cached.at) < PLAN_TTL_MS then
    return cached.plan
  end
  local plan = { venv = find_venv(file_dir), checker = {}, linter = {}, dir = {}, exe = {}, missing = {} }
  for kind, spec in pairs(KINDS) do
    local names, dir = find_configured(file, kind)
    local picked = plan[kind]
    for _, name in ipairs(names) do
      local use = name
      local path = name == "ty" and "ty" or executable(name, plan.venv)
      if not path and TOOLS[name].fallback then
        use = TOOLS[name].fallback
        path = executable(use, plan.venv)
      end
      if not path then
        table.insert(plan.missing, { name = name, dir = dir })
      elseif not plan.exe[use] then
        table.insert(picked, use)
        plan.exe[use], plan.dir[use] = path, dir
      end
    end
    if #picked == 0 then
      local default = spec.default
      local path = default == "ty" and "ty" or executable(default, plan.venv)
      if path then
        table.insert(picked, default)
        plan.exe[default] = path
      end
    end
  end
  for _, miss in ipairs(plan.missing) do
    local key = miss.name .. "\0" .. miss.dir
    if not warned[key] then
      warned[key] = true
      local kind = TOOLS[miss.name].kind
      local instead = plan[kind][1]
      vim.schedule(function()
        vim.notify(("%s is configured in %s but installed neither in its .venv nor on PATH, so %s"):format(
          miss.name, vim.fn.fnamemodify(miss.dir, ":~"),
          instead and (instead .. " " .. KINDS[kind].label .. " there instead") or "nothing " .. KINDS[kind].label .. " there"),
          vim.log.levels.WARN, { title = "Python tools" })
      end)
    end
  end
  plan_cache[file_dir] = { at = now, plan = plan }
  return plan
end

--- Whether the plan runs a tool.
---@param plan PythonToolPlan
---@param name string
local function runs(plan, name)
  return vim.tbl_contains(plan[TOOLS[name].kind], name)
end

--- A file the tools can check: a real path, and not a notebook opened through jupytext.
---@param file string
local function checkable(file)
  return file ~= "" and not file:match("^%a[%w+.-]*://") and not file:match("%.ipynb$")
end

-- =========================================================================
-- Language servers
-- =========================================================================

--- root_dir for a language server that only starts where the plan runs it. Its root is the folder
--- whose config picked it (type checkers read their config from the workspace root).
---@param name string
---@return fun(bufnr: integer, on_dir: fun(root: string))
function M.root_dir(name)
  return function(bufnr, on_dir)
    local file = vim.api.nvim_buf_get_name(bufnr)
    if not checkable(file) then return end
    local plan = M.plan(file)
    if not runs(plan, name) then return end
    on_dir(plan.dir[name] or vim.fs.root(bufnr, M.ROOT_MARKERS) or vim.fs.dirname(file))
  end
end

--- cmd that starts a server from the project's environment, with that environment activated, so
--- the server resolves imports against the project's packages.
---@param name string
---@param args string[]
---@param extra_env? table<string, string>
function M.cmd(name, args, extra_env)
  return function(dispatchers, config)
    local venv = find_venv(config.root_dir)
    local exe = executable(name, venv) or TOOLS[name].exe
    local env = venv_env(venv)
    if extra_env then
      env = vim.tbl_extend("force", env or {}, extra_env)
    end
    return vim.lsp.rpc.start(vim.list_extend({ exe }, args), dispatchers, { cwd = config.root_dir, env = env })
  end
end

--- Capabilities a diagnostics-only server keeps: document sync, diagnostics and code actions
--- (quick fixes such as Ruff's "Fix all" or an ignore comment).
local DIAGNOSTIC_CAPABILITIES = {
  textDocumentSync = true,
  notebookDocumentSync = true,
  diagnosticProvider = true,
  codeActionProvider = true,
  executeCommandProvider = true,
  workspace = true,
  positionEncoding = true,
}

--- on_init for servers that add diagnostics next to ty: drop their completion, hover, navigation
--- and other language features, so each of those comes once, from ty. Ruff keeps its formatting
--- capability so conform.nvim can format Python in-process without spawning a subprocess.
---@param client vim.lsp.Client
function M.diagnostics_only(client)
  local keep_formatting = client.name == "ruff"
  for key in pairs(client.server_capabilities or {}) do
    if not DIAGNOSTIC_CAPABILITIES[key]
      and not (keep_formatting and (key == "documentFormattingProvider" or key == "documentRangeFormattingProvider"))
    then
      client.server_capabilities[key] = nil
    end
  end
end

--- Whether ty should report type errors for the project at root: it does unless the project picks
--- other type checkers (and not ty) that are installed.
---@param root string? nil for a file outside any project
function M.ty_checks(root)
  if not root then return true end
  return runs(M.plan(root .. "/__init__.py"), "ty")
end

-- =========================================================================
-- Command-line checkers (mypy, flake8, pylint)
-- =========================================================================

local SEVERITY = vim.diagnostic.severity

--- Same file, after resolving symlinks.
local function same_file(a, b)
  if a == b then return true end
  return (vim.uv.fs_realpath(a) or a) == (vim.uv.fs_realpath(b) or b)
end

---@class PythonRunCtx
---@field file string
---@field exe string
---@field venv string?

---@class PythonRunner
---@field args fun(ctx: PythonRunCtx): string[]
---@field parse fun(stdout: string, ctx: PythonRunCtx): vim.Diagnostic.Set[]
---@field failed fun(code: integer): boolean Exit codes that mean the tool itself failed

---@type table<string, PythonRunner>
local RUNNERS = {}

RUNNERS.mypy = {
  args = function(ctx)
    local args = { "--show-column-numbers", "--show-error-end", "--show-error-codes", "--show-absolute-path",
      "--no-error-summary", "--no-pretty", "--no-color-output", "--hide-error-context" }
    -- A mypy from outside the project's environment still resolves imports from it.
    if ctx.venv and not vim.startswith(ctx.exe, ctx.venv) then
      local python = ctx.venv .. "/" .. BIN .. "/python" .. (WIN and ".exe" or "")
      if vim.uv.fs_stat(python) then vim.list_extend(args, { "--python-executable", python }) end
    end
    table.insert(args, ctx.file)
    return args
  end,
  parse = function(stdout, ctx)
    local items = {}
    for line in vim.gsplit(stdout, "\n", { plain = true }) do
      local path, l, c, el, ec, level, msg = line:match("^(.-):(%d+):(%d+):(%d+):(%d+): (%a+): (.*)$")
      if path and same_file(path, ctx.file) then
        local text, code = msg:match("^(.-)%s+%[([%w-]+)%]$")
        table.insert(items, {
          lnum = tonumber(l) - 1, col = tonumber(c) - 1,
          end_lnum = tonumber(el) - 1, end_col = tonumber(ec),
          severity = level == "error" and SEVERITY.ERROR or level == "warning" and SEVERITY.WARN or SEVERITY.HINT,
          message = text or msg, code = code,
        })
      end
    end
    return items
  end,
  failed = function(code) return code > 1 end,
}

RUNNERS.flake8 = {
  args = function(ctx) return { "--format=%(row)d:%(col)d:%(code)s:%(text)s", ctx.file } end,
  parse = function(stdout)
    local items = {}
    for line in vim.gsplit(stdout, "\n", { plain = true }) do
      local l, c, code, msg = line:match("^(%d+):(%d+):(%u+%d+):(.*)$")
      if l then
        local error = code:match("^E9") or code:match("^F82")
        table.insert(items, {
          lnum = tonumber(l) - 1, col = math.max(tonumber(c) - 1, 0),
          severity = error and SEVERITY.ERROR or SEVERITY.WARN, message = msg, code = code,
        })
      end
    end
    return items
  end,
  failed = function(code) return code > 1 end,
}

local PYLINT_SEVERITY = { fatal = SEVERITY.ERROR, error = SEVERITY.ERROR, warning = SEVERITY.WARN, refactor = SEVERITY.INFO, convention = SEVERITY.INFO, info = SEVERITY.HINT }

RUNNERS.pylint = {
  args = function(ctx) return { "--output-format=json", "--score=n", ctx.file } end,
  parse = function(stdout)
    local ok, messages = pcall(vim.json.decode, stdout ~= "" and stdout or "[]", { luanil = { object = true } })
    local items = {}
    for _, m in ipairs(ok and type(messages) == "table" and messages or {}) do
      table.insert(items, {
        lnum = math.max((m.line or 1) - 1, 0), col = m.column or 0,
        end_lnum = m.endLine and m.endLine - 1, end_col = m.endColumn,
        severity = PYLINT_SEVERITY[m.type] or SEVERITY.WARN, message = m.message, code = m.symbol,
      })
    end
    return items
  end,
  -- Bit 32 is a usage error; the others report what it found.
  failed = function(code) return code >= 32 end,
}

local namespaces = {} ---@type table<string, integer>
local function namespace(name)
  namespaces[name] = namespaces[name] or vim.api.nvim_create_namespace("python_tools." .. name)
  return namespaces[name]
end

---@class PythonQueue
---@field active_buf integer?
---@field active_task vim.async.Task?
---@field pending integer[] FIFO queue of buffers waiting for this tool in this folder
---@field pending_set table<integer, true>
---@field worker vim.async.Task?

local queues = {} ---@type table<string, PythonQueue> per tool and working directory
local enqueue

--- Run one tool subprocess for a buffer inside a cancellable vim.async task.
---@async
---@param bufnr integer
---@param name string
---@param ctx PythonRunCtx
---@param cwd string
---@param on_progress fun(handle: table)
local function execute_run(bufnr, name, ctx, cwd, on_progress)
  local runner = RUNNERS[name]
  local progress
  -- Only show progress when a check takes longer than 300 ms, so fast runs stay quiet.
  local timer = vim.async.run(function()
    vim.async.sleep(300)
    if _G.Tool_Progress then
      progress = _G.Tool_Progress.start({ client = name, title = "Checking", message = vim.fs.basename(ctx.file) })
      on_progress(progress)
    end
  end)
  local ok, out = vim.async.pawait(3, vim.system, vim.list_extend({ ctx.exe }, runner.args(ctx)),
    { cwd = cwd, env = venv_env(ctx.venv), text = true })
  timer:close()
  vim.async.pawait(timer)
  vim.async.await(vim.schedule)
  if not ok then
    if progress then progress:cancel() end
    return
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    if progress then progress:cancel() end
    return
  end
  if runner.failed(out.code) then
    if progress then progress:fail() end
    local msg = vim.trim((out.stderr ~= "" and out.stderr) or out.stdout or "")
    vim.notify(("%s exited with %d%s"):format(name, out.code, msg ~= "" and (":\n" .. msg) or ""), vim.log.levels.ERROR, { title = "Python tools" })
  else
    local parsed, items = pcall(runner.parse, out.stdout or "", ctx)
    items = parsed and items or {}
    for _, item in ipairs(items) do item.source = name end
    vim.diagnostic.set(namespace(name), bufnr, items)
    if progress then progress:finish() end
  end
end

--- Run queued checks for one tool and folder in FIFO order, one subprocess at a time.
---@async
---@param key string
---@param name string
---@param cwd string
---@param q PythonQueue
local function drain_queue(key, name, cwd, q)
  while #q.pending > 0 do
    local bufnr = table.remove(q.pending, 1)
    q.pending_set[bufnr] = nil
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      local file = vim.api.nvim_buf_get_name(bufnr)
      local plan = M.plan(file)
      if runs(plan, name) then
        local target_cwd = plan.dir[name] or vim.fs.dirname(file)
        if target_cwd ~= cwd then
          -- The buffer's config moved it to another folder; hand it over there.
          enqueue(bufnr, name, target_cwd)
        else
          local ctx = { file = file, exe = plan.exe[name], venv = plan.venv }
          local progress
          local finished = false
          local run_task = vim.async.run(function()
            execute_run(bufnr, name, ctx, cwd, function(handle) progress = handle end)
            finished = true
          end)
          q.active_buf = bufnr
          q.active_task = run_task
          run_task:on_complete(function()
            if not finished and progress then
              vim.schedule(function() progress:cancel() end)
            end
          end)
          vim.async.pawait(run_task)
          q.active_buf = nil
          q.active_task = nil
          -- Cancellation from vim.system's libuv exit callback resumes in a fast event context.
          if vim.in_fast_event() then vim.async.await(vim.schedule) end
        end
      end
    end
  end
  q.worker = nil
  if queues[key] == q then queues[key] = nil end
end

--- Enqueue a buffer for a command-line checker in its folder. Saving the same buffer while it is
--- already running cancels the stale subprocess and schedules a fresh run immediately next.
---@param bufnr integer
---@param name string
---@param cwd string
enqueue = function(bufnr, name, cwd)
  local key = name .. "\0" .. cwd
  local q = queues[key]
  if not q then
    q = { pending = {}, pending_set = {} }
    queues[key] = q
  end
  if q.active_buf == bufnr and q.active_task then
    -- The same buffer again (saved twice): stop the stale run and re-run it next.
    if not q.pending_set[bufnr] then
      q.pending_set[bufnr] = true
      table.insert(q.pending, 1, bufnr)
    end
    q.active_task:close()
    return
  end
  if not q.pending_set[bufnr] then
    q.pending_set[bufnr] = true
    table.insert(q.pending, bufnr)
  end
  if not q.worker then
    local worker = vim.async.run(drain_queue, key, name, cwd, q)
    q.worker = worker
    worker:on_complete(function()
      if q.worker == worker then
        q.worker = nil
        q.active_buf = nil
        q.active_task = nil
      end
      if queues[key] == q and #q.pending == 0 then queues[key] = nil end
    end)
  end
end

--- Run one command-line checker on a buffer.
---@param bufnr integer
---@param name string
---@param plan PythonToolPlan
local function run_tool(bufnr, name, plan)
  local file = vim.api.nvim_buf_get_name(bufnr)
  local cwd = plan.dir[name] or vim.fs.dirname(file)
  enqueue(bufnr, name, cwd)
end

--- Run the buffer's command-line checkers, and clear the diagnostics of the ones it no longer uses.
---@param bufnr integer
function M.lint(bufnr)
  if vim.bo[bufnr].buftype ~= "" or vim.b[bufnr].large_file then return end
  local file = vim.api.nvim_buf_get_name(bufnr)
  if not checkable(file) then return end
  local plan = M.plan(file)
  for name in pairs(RUNNERS) do
    if runs(plan, name) then
      run_tool(bufnr, name, plan)
    elseif namespaces[name] then
      vim.diagnostic.reset(namespaces[name], bufnr)
    end
  end
end

-- =========================================================================
-- :PythonTools
-- =========================================================================

--- Describe the tools for the current buffer.
function M.info()
  local file = vim.api.nvim_buf_get_name(0)
  if not checkable(file) then
    return vim.notify("No Python file in this buffer", vim.log.levels.INFO, { title = "Python tools" })
  end
  local plan = M.plan(file)
  local home = function(p) return vim.fn.fnamemodify(p, ":~") end
  local lines = {}
  for _, kind in ipairs({ "checker", "linter" }) do
    local parts = {}
    for _, name in ipairs(plan[kind]) do
      local from = plan.dir[name] and ("config in " .. home(plan.dir[name])) or "default"
      local exe = name == "ty" and vim.fn.exepath("ty") or plan.exe[name]
      table.insert(parts, ("%s (%s, %s)"):format(name, from, home(exe ~= "" and exe or "?")))
    end
    table.insert(lines, (kind == "checker" and "Type checking: " or "Linting:       ") .. (#parts > 0 and table.concat(parts, ", ") or "none"))
  end
  if not runs(plan, "ty") then table.insert(lines, "ty:            completion, hover, navigation and renames (type errors off)") end
  for _, miss in ipairs(plan.missing) do
    table.insert(lines, ("Not installed: %s (configured in %s)"):format(miss.name, home(miss.dir)))
  end
  table.insert(lines, "Environment:   " .. (plan.venv and home(plan.venv) or "none (tools from PATH)"))
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "Python tools" })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("python_tools", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "python",
    callback = function(ev) M.lint(ev.buf) end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = {
      "pyproject.toml", "ty.toml", "ruff.toml", ".ruff.toml", "pyrefly.toml",
      "mypy.ini", ".mypy.ini", "setup.cfg", "tox.ini", ".flake8",
      "pyrightconfig.json", "pylintrc", ".pylintrc", "pylintrc.toml", ".pylintrc.toml",
    },
    callback = clear_plan_cache,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(ev)
      if vim.bo[ev.buf].filetype == "python" then M.lint(ev.buf) end
    end,
  })
  vim.api.nvim_create_user_command("PythonTools", M.info, { desc = "Show the Python type checkers and linters for this buffer" })
end

return M
