-- Formatter config discovery, shared by every formatter in the conform spec (init.lua).
--
-- Each formatter uses the nearest config file of its own between the file being formatted and its
-- project root (the open project, else the Git root; outside a project, only the file's own
-- folder), so a subfolder's config overrides the root's. The project's config is handed to the
-- formatter exactly as written, with no overrides. Files without one get the personal defaults in
-- formatters/ (clang-format.yaml, rustfmt.toml, taplo.toml, ruff.toml, oxfmt.json).
--
-- Where the configs live is cached per project, so formatting never walks the filesystem: a
-- project is scanned once in the background with fd (rg as a fallback), honouring .gitignore, when
-- it is first seen (at startup, on :cd, or when one of its files opens). After that a folder and
-- everything below it is rescanned when a file is created there: a new file saved from Neovim, an
-- add, rename, move, copy or delete in the file explorer, or a change the explorer's watcher sees.
-- Returning to Neovim (FocusGained) or leaving a terminal rescans the whole project, to catch files
-- made by other programs. A lookup is then a few table reads plus one fs_stat to confirm the hit
-- still exists. Each config found shows as a bottom-right progress line ("Found sub/.clang-format
-- clang-format"), at startup or as soon as it appears. `:FormatConfigs` lists them and shows
-- which config the current buffer uses; `:FormatConfigs!` rescans the project first.
local M = {}

local uv = vim.uv
local FORMATTERS_DIR = vim.fn.stdpath("config") .. "/formatters"

--- Personal defaults, used only when the project has no config for that formatter.
M.DEFAULTS = {
  ["clang-format"] = FORMATTERS_DIR .. "/clang-format.yaml",
  rustfmt = FORMATTERS_DIR .. "/rustfmt.toml",
  taplo = FORMATTERS_DIR .. "/taplo.toml",
  ruff = FORMATTERS_DIR .. "/ruff.toml",
  oxfmt = FORMATTERS_DIR .. "/oxfmt.json",
}

--- Config names per formatter. Within one folder, earlier names win, in each tool's own order.
M.NAMES = {
  ["clang-format"] = { ".clang-format", "_clang-format" },
  rustfmt = { ".rustfmt.toml", "rustfmt.toml" },
  taplo = { ".taplo.toml", "taplo.toml" },
  oxfmt = {
    ".oxfmtrc.json", ".oxfmtrc.jsonc",
    "oxfmt.config.ts", "oxfmt.config.mts", "oxfmt.config.cts", "oxfmt.config.js", "oxfmt.config.mjs", "oxfmt.config.cjs",
  },
  prettier = {
    ".prettierrc", ".prettierrc.json", ".prettierrc.json5", ".prettierrc.yaml", ".prettierrc.yml", ".prettierrc.toml",
    ".prettierrc.js", ".prettierrc.mjs", ".prettierrc.cjs", ".prettierrc.ts", ".prettierrc.mts", ".prettierrc.cts",
    "prettier.config.js", "prettier.config.mjs", "prettier.config.cjs", "prettier.config.ts", "prettier.config.mts", "prettier.config.cts",
    -- These count only when they contain a "prettier" key.
    "package.json", "package.yaml",
  },
  -- Ruff's order within a folder; pyproject.toml counts only with [tool.ruff…] or [tool.black].
  python = { ".ruff.toml", "ruff.toml", "pyproject.toml" },
}

local JS_NAMES = vim.list_extend(vim.deepcopy(M.NAMES.oxfmt), M.NAMES.prettier)
local ALL_NAMES, NAME_SET = {}, {}
for _, names in pairs(M.NAMES) do
  for _, name in ipairs(names) do
    if not NAME_SET[name] then
      NAME_SET[name] = true
      table.insert(ALL_NAMES, name)
    end
  end
end
table.sort(ALL_NAMES)

-- ---------------------------------------------------------------------------------------------
-- Content checks (package.json "prettier" key, pyproject.toml headers), cached until the file
-- changes.
-- ---------------------------------------------------------------------------------------------
local check_cache = {} ---@type table<string, {key: string, value: any}>

---@param path string
---@param kind string Cache namespace
---@param fn fun(path: string): any
local function cached_check(path, kind, fn)
  local stat = uv.fs_stat(path)
  if not stat then return nil end
  local key = stat.mtime.sec .. "." .. stat.mtime.nsec .. ":" .. stat.size
  local id = kind .. "\0" .. path
  local hit = check_cache[id]
  if hit and hit.key == key then return hit.value end
  local value = fn(path)
  check_cache[id] = { key = key, value = value }
  return value
end

--- Whether a package.json or package.yaml holds a "prettier" key.
---@param path string
---@return boolean
function M.has_prettier_key(path)
  return cached_check(path, "prettier-key", function(p)
    local ok, lines = pcall(vim.fn.readfile, p)
    if not ok then return false end
    if p:match("%.json$") then
      local decoded, pkg = pcall(vim.json.decode, table.concat(lines, "\n"))
      return decoded and type(pkg) == "table" and pkg.prettier ~= nil
    end
    for _, line in ipairs(lines) do
      if line:match("^prettier:") then return true end
    end
    return false
  end) == true
end

local function toml_headers(path) return require("python_tools").config_headers(path) or {} end

---@param headers table<string, true>
---@param section string
local function has_section(headers, section)
  if headers[section] then return true end
  local prefix = section .. "."
  for header in pairs(headers) do
    if header:sub(1, #prefix) == prefix then return true end
  end
  return false
end

-- ---------------------------------------------------------------------------------------------
-- Projects and their cached configs
-- ---------------------------------------------------------------------------------------------
local HOME = vim.fs.normalize(uv.os_homedir() or "~")

---@class FormatConfigsProject
---@field state "scanning"|"ready"|"walk" walk: too large to scan ($HOME, /) or no scanner; look up with fs_stat
---@field project boolean false: a lone folder outside any project, read with one fs_scandir
---@field dirs table<string, table<string, true>> folder -> config names present there
---@field pending table<string, true> folders waiting to be rescanned
---@field running integer scans in flight
---@field timer? uv.uv_timer_t
local projects = {} ---@type table<string, FormatConfigsProject>
local root_cache = {} ---@type table<string, string|false>

--- The root that bounds the config search for `filename`: the open project when it holds the
--- file, else the Git root, else the file's own folder (`false` as the second value).
---@param filename string Absolute path
---@return string root, boolean is_project
function M.root(filename)
  local open = _G._project_root
  if open and vim.fs.relpath(open, filename) then return open, true end
  local dir = vim.fs.dirname(filename)
  local git = root_cache[dir]
  if git == nil then
    git = vim.fs.root(filename, ".git") or false
    root_cache[dir] = git
  end
  if git then return git, true end
  return dir, false
end

local function in_tree(dir, top) return dir == top or dir:sub(1, #top + 1) == (top == "/" and "/" or top .. "/") end

local scanner ---@type false|fun(dir: string): string[]
local function scan_cmd(dir)
  if scanner == nil then
    local fd = (vim.fn.executable("fd") == 1 and "fd") or (vim.fn.executable("fdfind") == 1 and "fdfind")
    if fd then
      local glob = "{" .. table.concat(ALL_NAMES, ",") .. "}"
      scanner = function(d)
        return { fd, "--hidden", "--type", "f", "--exclude", ".git", "--absolute-path", "--color", "never", "--glob", glob, d }
      end
    elseif vim.fn.executable("rg") == 1 then
      scanner = function(d)
        local cmd = { "rg", "--files", "--hidden", "--no-messages", "--glob", "!.git" }
        for _, name in ipairs(ALL_NAMES) do vim.list_extend(cmd, { "--glob", name }) end
        table.insert(cmd, d)
        return cmd
      end
    else
      scanner = false
    end
  end
  return scanner and scanner(dir) or nil
end

---@param stdout string
---@return table<string, table<string, true>>
local function parse_scan(stdout)
  local found = {}
  for line in stdout:gmatch("[^\r\n]+") do
    local path = vim.fs.normalize(line)
    local name = vim.fs.basename(path)
    if NAME_SET[name] then
      local dir = vim.fs.dirname(path)
      found[dir] = found[dir] or {}
      found[dir][name] = true
    end
  end
  return found
end

---@param dir string
---@return table<string, table<string, true>>
local function scan_shallow(dir)
  local found = {}
  local handle = uv.fs_scandir(dir)
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if NAME_SET[name] and kind ~= "directory" then
      found[dir] = found[dir] or {}
      found[dir][name] = true
    end
  end
  return found
end

--- Replace what is cached at `top` and below with `found`; return the configs that are new.
---@param project FormatConfigsProject
---@param top string
---@param found table<string, table<string, true>>
---@return string[]
local function merge(project, top, found)
  local old = {}
  for dir, names in pairs(project.dirs) do
    if in_tree(dir, top) then
      old[dir] = names
      project.dirs[dir] = nil
    end
  end
  local added = {}
  for dir, names in pairs(found) do
    project.dirs[dir] = names
    for name in pairs(names) do
      if not (old[dir] and old[dir][name]) then table.insert(added, dir .. "/" .. name) end
    end
  end
  table.sort(added)
  return added
end

-- ---------------------------------------------------------------------------------------------
-- Which formatter a config file belongs to, and the bottom-right "Found" lines
-- ---------------------------------------------------------------------------------------------
local function list_has(list, value) return vim.list_contains(list, value) end

--- The project's own Prettier for a Prettier config: node_modules/.bin/prettier in the config's
--- folder or any folder above it up to the root, else a `prettier` on PATH.
---@param config string Path of the Prettier config
---@return string? executable
function M.prettier_bin(config)
  local root = M.root(config)
  local exe = vim.fn.has("win32") == 1 and "prettier.cmd" or "prettier"
  for dir in vim.fs.parents(config) do
    local bin = dir .. "/node_modules/.bin/" .. exe
    if uv.fs_stat(bin) then return bin end
    if dir == root then break end
  end
  if M._global_prettier == nil then M._global_prettier = vim.fn.exepath("prettier") end
  return M._global_prettier ~= "" and M._global_prettier or nil
end

--- Formatters that read the config file at `path`.
---@param path string
---@return string[]
function M.tools_for(path)
  local name = vim.fs.basename(path)
  local tools = {}
  for _, tool in ipairs({ "clang-format", "rustfmt", "taplo", "oxfmt" }) do
    if list_has(M.NAMES[tool], name) then table.insert(tools, tool) end
  end
  if list_has(M.NAMES.prettier, name) and (not name:match("^package%.") or M.has_prettier_key(path)) then
    table.insert(tools, M.prettier_bin(path) and "prettier" or "oxfmt (Prettier config)")
  end
  if name == "ruff.toml" or name == ".ruff.toml" then
    table.insert(tools, "ruff")
  elseif name == "pyproject.toml" then
    local headers = toml_headers(path)
    if has_section(headers, "tool.ruff") then table.insert(tools, "ruff") end
    if has_section(headers, "tool.black") then table.insert(tools, "black") end
  end
  return tools
end

local warm_rustfmt -- defined below

---@param root string
---@param added string[]
---@param tries? integer
local function announce(root, added, tries)
  if #added == 0 then return end
  -- The lines draw through noice, which loads on VeryLazy; a startup scan can finish first.
  if not (_G.Tool_Progress and package.loaded["noice"]) then
    if (tries or 0) < 50 then vim.defer_fn(function() announce(root, added, (tries or 0) + 1) end, 100) end
    return
  end
  local by_tool, order = {}, {}
  for _, path in ipairs(added) do
    for _, tool in ipairs(M.tools_for(path)) do
      if not by_tool[tool] then
        by_tool[tool] = {}
        table.insert(order, tool)
      end
      table.insert(by_tool[tool], vim.fs.relpath(root, path) or path)
      if tool == "rustfmt" then warm_rustfmt(path) end
    end
  end
  for _, tool in ipairs(order) do
    local list = by_tool[tool]
    local title = "Found " .. list[1] .. (#list > 1 and (" +" .. (#list - 1) .. " more") or "")
    _G.Tool_Progress.start({ client = tool, title = "Finding configs" }):finish({ title = title, linger = 2500 })
  end
end

-- ---------------------------------------------------------------------------------------------
-- Scanning
-- ---------------------------------------------------------------------------------------------
local flush -- defined below

---@param root string
---@param top string Folder to scan, recursively
local function run_scan(root, top)
  local project = projects[root]
  local cmd = scan_cmd(top)
  if not cmd then
    project.state = "walk"
    return
  end
  project.running = project.running + 1
  local ok = pcall(vim.system, cmd, { text = true, timeout = 15000 }, vim.schedule_wrap(function(res)
    project.running = project.running - 1
    local failed = res.signal ~= 0 or (res.code ~= 0 and res.code ~= 1) or (res.code == 1 and (res.stderr or "") ~= "")
    if failed then
      -- A first scan that fails leaves the project on fs_stat lookups, which are always right.
      if project.state == "scanning" then project.state = "walk" end
    else
      local added = merge(project, top, parse_scan(res.stdout or ""))
      project.state = "ready"
      announce(root, added)
    end
    if project.running == 0 and next(project.pending) then flush(root) end
  end))
  if not ok then
    project.running = project.running - 1
    project.state = "walk"
  end
end

--- Rescan every pending folder of a project, skipping folders inside another pending one.
---@param root string
flush = function(root)
  local project = projects[root]
  if not project or project.running > 0 then return end
  local dirs = vim.tbl_keys(project.pending)
  project.pending = {}
  if project.state == "walk" then return end
  if not project.project then
    announce(root, merge(project, root, scan_shallow(root)))
    return
  end
  table.sort(dirs, function(a, b) return #a < #b end)
  local tops = {}
  for _, dir in ipairs(dirs) do
    local covered = false
    for _, top in ipairs(tops) do
      if in_tree(dir, top) then covered = true break end
    end
    if not covered and in_tree(dir, root) then table.insert(tops, dir) end
  end
  for _, top in ipairs(tops) do run_scan(root, top) end
end

---@param root string
---@param is_project boolean
---@return FormatConfigsProject
local function ensure(root, is_project)
  local project = projects[root]
  if project then return project end
  project = { state = "ready", project = is_project, dirs = {}, pending = {}, running = 0 }
  projects[root] = project
  if not is_project then
    announce(root, merge(project, root, scan_shallow(root)))
  elseif root == HOME or root == "/" or root:match("^%a:/?$") then
    project.state = "walk"
  else
    project.state = "scanning"
    run_scan(root, root)
  end
  return project
end

--- Make sure the project holding `filename` is cached (scanning it in the background if new).
---@param filename string
function M.ensure(filename)
  if filename == "" or filename:match("^%a[%w+.-]*://") then return end
  ensure(M.root(filename))
end

--- Rescan `dir` and everything below it, shortly (requests within 150 ms are batched).
---@param dir string
function M.rescan(dir)
  dir = vim.fs.normalize(dir)
  local root, is_project = M.root(dir .. "/_")
  local project = projects[root]
  if not project then
    ensure(root, is_project)
    return
  end
  if project.state == "walk" then return end
  project.pending[dir] = true
  if project.state == "scanning" or project.running > 0 then return end -- flushed when it ends
  project.timer = project.timer or uv.new_timer()
  project.timer:start(150, 0, vim.schedule_wrap(function() flush(root) end))
end

-- ---------------------------------------------------------------------------------------------
-- Lookups
-- ---------------------------------------------------------------------------------------------

--- Walk from the file's folder up to its root, calling `fn(dir, present)` for each folder that
--- holds any of `names` (`present`: name -> path), nearest first, until `fn` returns true.
---@param filename string
---@param names string[]
---@param fn fun(dir: string, present: table<string, string>): boolean?
local function each_config_dir(filename, names, fn)
  if filename == "" or filename:match("^%a[%w+.-]*://") then return end
  local root, is_project = M.root(filename)
  local project = ensure(root, is_project)
  local cached = project.state == "ready"
  for dir in vim.fs.parents(filename) do
    local present
    local set = cached and project.dirs[dir]
    for _, name in ipairs(names) do
      if (not cached) or (set and set[name]) then
        local path = dir .. "/" .. name
        if uv.fs_stat(path) then
          present = present or {}
          present[name] = path
        elseif set then
          set[name] = nil -- deleted since the last scan
        end
      end
    end
    if present and fn(dir, present) then return end
    if dir == root then return end
  end
end

--- The nearest config named in `names` between `filename` and its root, or nil.
---@param filename string
---@param names string[]
---@return string?
function M.find(filename, names)
  local found
  each_config_dir(filename, names, function(_, present)
    for _, name in ipairs(names) do
      if present[name] then
        found = present[name]
        return true
      end
    end
  end)
  return found
end

--- The nearest oxfmt or Prettier config for a JS/TS/CSS/HTML/JSON/YAML/Markdown file. At the same
--- level an oxfmt config beats a Prettier config.
---@param filename string
---@return "oxfmt"|"prettier"|nil kind, string? path, string root
function M.js(filename)
  local kind, found
  each_config_dir(filename, JS_NAMES, function(_, present)
    for _, name in ipairs(M.NAMES.oxfmt) do
      if present[name] then
        kind, found = "oxfmt", present[name]
        return true
      end
    end
    for _, name in ipairs(M.NAMES.prettier) do
      local path = present[name]
      if path and (not name:match("^package%.") or M.has_prettier_key(path)) then
        kind, found = "prettier", path
        return true
      end
    end
  end)
  return kind, found, (M.root(filename))
end

--- Python formats with Ruff, whose default style is Black's, unless the project formats with
--- Black. Going up from the file to the root, the nearest folder that configures either decides:
---   [tool.ruff.format] in pyproject.toml, or [format] in ruff.toml -> Ruff
---   [tool.black] in pyproject.toml                                  -> Black
---   any other Ruff config ([tool.ruff…], ruff.toml, .ruff.toml)     -> Ruff
---@param filename string
---@return "black"|"ruff_format" formatter, string? config The project config it reads, or nil for the default
function M.python(filename)
  local fmt, config = "ruff_format", nil
  each_config_dir(filename, M.NAMES.python, function(_, present)
    local pyproject_path = present["pyproject.toml"]
    local pyproject = pyproject_path and toml_headers(pyproject_path) or {}
    local ruff_path = present[".ruff.toml"] or present["ruff.toml"]
    local ruff_toml = ruff_path and toml_headers(ruff_path)
    if pyproject["tool.ruff.format"] or (ruff_toml and ruff_toml.format) then
      fmt, config = "ruff_format", ruff_path or pyproject_path
      return true
    end
    if pyproject["tool.black"] then
      fmt, config = "black", pyproject_path
      return true
    end
    if ruff_path then
      fmt, config = "ruff_format", ruff_path
      return true
    end
    if has_section(pyproject, "tool.ruff") then
      fmt, config = "ruff_format", pyproject_path
      return true
    end
  end)
  return fmt, config
end

-- ---------------------------------------------------------------------------------------------
-- rustfmt: options stable rustfmt would skip, and the edition a config sets
-- ---------------------------------------------------------------------------------------------
local RUSTFMT_UNSTABLE = "can't set `([^`]+)`, unstable features are only available in nightly"
local rustfmt_warned = {} ---@type table<string, true>

---@param stderr string
local function parse_unstable(stderr)
  local list = {}
  for opt in (stderr or ""):gmatch(RUSTFMT_UNSTABLE) do table.insert(list, opt) end
  return list
end

--- Options in a rustfmt config that the toolchain rustfmt runs with in that folder would skip
--- (nightly-only options on stable). Probed once per config change; warm_rustfmt probes in the
--- background as soon as a config is found, so formatting rarely waits for it.
---@param path string
---@return string[]
function M.rustfmt_unstable(path)
  return cached_check(path, "rustfmt-unstable", function(p)
    local ok, res = pcall(function()
      return vim.system({ "rustfmt", "--config-path", p, "--emit", "stdout" }, { stdin = "", text = true, cwd = vim.fs.dirname(p) }):wait(3000)
    end)
    return ok and res and parse_unstable(res.stderr) or {}
  end) or {}
end

warm_rustfmt = function(path)
  local stat = uv.fs_stat(path)
  if not stat or vim.fn.executable("rustfmt") ~= 1 then return end
  local key = stat.mtime.sec .. "." .. stat.mtime.nsec .. ":" .. stat.size
  local id = "rustfmt-unstable\0" .. path
  if check_cache[id] and check_cache[id].key == key then return end
  pcall(vim.system, { "rustfmt", "--config-path", path, "--emit", "stdout" }, { stdin = "", text = true, cwd = vim.fs.dirname(path), timeout = 5000 }, vim.schedule_wrap(function(res)
    if res.code == 0 or res.code == 1 then check_cache[id] = { key = key, value = parse_unstable(res.stderr) } end
  end))
end

local nightly_rustfmt ---@type boolean?
--- Whether a rustup nightly toolchain with rustfmt is installed. Only then is `+nightly` passed:
--- on a machine without it, `rustfmt +nightly` would make rustup download the whole toolchain.
---@return boolean
function M.has_nightly_rustfmt()
  if nightly_rustfmt == nil then
    local rustup_home = vim.env.RUSTUP_HOME or (HOME .. "/.rustup")
    nightly_rustfmt = vim.fn.executable("rustup") == 1
      and #vim.fn.glob(rustup_home .. "/toolchains/nightly-*/bin/rustfmt*", false, true) > 0
  end
  return nightly_rustfmt
end

--- "+nightly" when the config sets nightly-only options and nightly rustfmt is installed. Without
--- nightly, warn once per config version that those options can't apply, instead of letting
--- stable rustfmt skip them silently.
---@param path string
---@return string?
function M.rustfmt_toolchain(path)
  local unstable = M.rustfmt_unstable(path)
  if #unstable == 0 then return nil end
  if M.has_nightly_rustfmt() then return "+nightly" end
  local key = path .. ":" .. table.concat(unstable, ",")
  if not rustfmt_warned[key] then
    rustfmt_warned[key] = true
    vim.notify(("%s sets nightly-only options that stable rustfmt skips:\n  %s\nInstall nightly rustfmt to apply them: rustup toolchain install nightly --component rustfmt")
      :format(path, table.concat(unstable, "\n  ")), vim.log.levels.WARN, { title = "rustfmt" })
  end
  return nil
end

--- Whether a rustfmt config sets `edition` itself (then conform's --edition from Cargo.toml would
--- override it, so it is left off).
---@param path string
---@return boolean
function M.rustfmt_sets_edition(path)
  return cached_check(path, "rustfmt-edition", function(p)
    local ok, lines = pcall(vim.fn.readfile, p)
    for _, line in ipairs(ok and lines or {}) do
      if line:match("^%s*edition%s*=") then return true end
    end
    return false
  end) == true
end

-- ---------------------------------------------------------------------------------------------
-- :FormatConfigs
-- ---------------------------------------------------------------------------------------------
local function short(path) return vim.fn.fnamemodify(path, ":~") end

--- Which config the formatter of buffer `bufnr` reads, as one line.
---@param bufnr integer
---@return string
function M.describe_buffer(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local ft = vim.bo[bufnr].filetype
  local function line(tool, path, default)
    return ("%s: %s"):format(tool, path and short(path) or ("default " .. short(default)))
  end
  if ft == "c" or ft == "cpp" then return line("clang-format", M.find(name, M.NAMES["clang-format"]), M.DEFAULTS["clang-format"]) end
  if ft == "rust" then
    local path = M.find(name, M.NAMES.rustfmt)
    return line("rustfmt", path, M.DEFAULTS.rustfmt) .. (path and M.rustfmt_toolchain(path) and " (nightly)" or "")
  end
  if ft == "toml" then return line("taplo", M.find(name, M.NAMES.taplo), M.DEFAULTS.taplo) end
  if ft == "python" then
    local fmt, path = M.python(name)
    return line(fmt == "black" and "black" or "ruff", path, M.DEFAULTS.ruff)
  end
  if list_has({ "javascript", "typescript", "javascriptreact", "typescriptreact", "css", "html", "json", "yaml", "markdown" }, ft) then
    local kind, path = M.js(name)
    if kind == "prettier" then
      local bin = M.prettier_bin(path)
      return bin and line("prettier", path) or (line("oxfmt", path) .. " (converted from Prettier)")
    end
    return kind and line("oxfmt", path) or "oxfmt: global style " .. short(M.DEFAULTS.oxfmt) .. " (plus the buffer's .editorconfig)"
  end
  if ft == "go" or ft == "java" then return (ft == "go" and "gofmt" or "google-java-format") .. ": no config files (fixed style)" end
  return ("no formatter config for filetype '%s'"):format(ft)
end

local function show(root)
  local project = projects[root]
  local lines = {}
  if not project then
    table.insert(lines, short(root) .. ": not scanned yet")
  else
    local state = ({ scanning = "scanning…", ready = project.project and "scanned" or "folder only", walk = "not scanned, configs looked up on each save" })[project.state]
    table.insert(lines, ("%s (%s)"):format(short(root), state))
    local by_tool, order = {}, {}
    for dir, names in pairs(project.dirs) do
      for cfg in pairs(names) do
        local path = dir .. "/" .. cfg
        for _, tool in ipairs(M.tools_for(path)) do
          if not by_tool[tool] then
            by_tool[tool] = {}
            table.insert(order, tool)
          end
          table.insert(by_tool[tool], vim.fs.relpath(root, path) or path)
        end
      end
    end
    table.sort(order)
    for _, tool in ipairs(order) do
      table.sort(by_tool[tool])
      table.insert(lines, ("  %s: %s"):format(tool, table.concat(by_tool[tool], ", ")))
    end
    if #order == 0 then table.insert(lines, "  no formatter configs: every formatter uses its default in " .. short(FORMATTERS_DIR)) end
  end
  if vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) ~= "" then
    table.insert(lines, "This buffer: " .. M.describe_buffer(0))
  end
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "Formatter configs" })
end

-- ---------------------------------------------------------------------------------------------
-- Setup: when to scan and rescan
-- ---------------------------------------------------------------------------------------------
local recent_writes = {} ---@type table<string, integer> folder -> uv.now() of Neovim's last save there

--- A change the file explorer reported in `path` (a folder, or a file inside one).
---@param path string
local function on_explorer_change(path)
  if not path or path == "" then return end
  local dir = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
  dir = vim.fs.normalize(dir)
  -- The watcher also fires for Neovim's own saves of existing files; those create nothing.
  local wrote = recent_writes[dir]
  if wrote and uv.now() - wrote < 1000 then return end
  M.rescan(dir)
end

--- The explorer calls Tree:refresh(dir) after every add, rename, move, copy and delete, and its
--- watcher calls it when an open folder changes on disk. Hook it to rescan that folder.
local function hook_explorer()
  local ok, tree = pcall(require, "snacks.explorer.tree")
  if not ok or type(tree) ~= "table" or tree._format_configs_hooked then return end
  local refresh = tree.refresh
  if type(refresh) ~= "function" then return end
  tree._format_configs_hooked = true
  tree.refresh = function(self, path, ...)
    local ret = refresh(self, path, ...)
    vim.schedule(function() on_explorer_change(path) end)
    return ret
  end
end

local last_project_rescan = {} ---@type table<string, integer>
local function rescan_current_project()
  local name = vim.api.nvim_buf_get_name(0)
  local root, is_project
  if name ~= "" and vim.bo.buftype == "" and not name:match("^%a[%w+.-]*://") then
    root, is_project = M.root(name)
  elseif _G._project_root then
    root, is_project = _G._project_root, true
  end
  if not (root and is_project and projects[root]) then return end
  local now = uv.now()
  if now - (last_project_rescan[root] or 0) < 2000 then return end
  last_project_rescan[root] = now
  M.rescan(root)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("FormatConfigs", { clear = true })

  local function ensure_cwd()
    local cwd = vim.fn.getcwd(-1, -1)
    local root, is_project = M.root(cwd .. "/_")
    if is_project then ensure(root, true) end
  end

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VeryLazy",
    once = true,
    callback = function()
      ensure_cwd()
      hook_explorer()
    end,
  })
  -- Opening a project (:cd, the project picker, a restored session); scheduled so the picker has
  -- set _G._project_root after its :cd.
  vim.api.nvim_create_autocmd("DirChanged", {
    group = group,
    pattern = "global",
    callback = function()
      root_cache = {}
      vim.schedule(ensure_cwd)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = group,
    callback = function(args)
      if vim.bo[args.buf].buftype == "" then M.ensure(vim.api.nvim_buf_get_name(args.buf)) end
    end,
  })
  -- A file saved for the first time was just created: rescan its folder and below.
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function(args)
      local name = args.match ~= "" and vim.fn.fnamemodify(args.match, ":p") or ""
      vim.b[args.buf]._format_configs_new = name ~= "" and uv.fs_stat(name) == nil or nil
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args)
      local name = vim.fn.fnamemodify(args.match, ":p")
      if name == "" or name:match("^%a[%w+.-]*://") then return end
      local dir = vim.fs.dirname(vim.fs.normalize(name))
      recent_writes[dir] = uv.now()
      if vim.b[args.buf]._format_configs_new then
        vim.b[args.buf]._format_configs_new = nil
        M.rescan(dir)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "FocusGained", "TermLeave" }, {
    group = group,
    callback = function() vim.schedule(rescan_current_project) end,
  })
  -- The explorer may load after VeryLazy; hook it whenever its module is first required.
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "snacks_*",
    callback = hook_explorer,
  })

  vim.api.nvim_create_user_command("FormatConfigs", function(opts)
    local name = vim.api.nvim_buf_get_name(0)
    local root, is_project
    if name ~= "" and vim.bo.buftype == "" and not name:match("^%a[%w+.-]*://") then
      root, is_project = M.root(name)
    else
      root, is_project = M.root(vim.fn.getcwd(-1, -1) .. "/_")
      if not is_project then root = nil end
    end
    if not root then
      vim.notify("No project here: open a file or a project first", vim.log.levels.INFO, { title = "Formatter configs" })
      return
    end
    if opts.bang and projects[root] then
      M.rescan(root)
      vim.defer_fn(function() show(root) end, 500)
    else
      ensure(root, is_project)
      show(root)
    end
  end, { bang = true, desc = "List formatter configs in this project (! rescans first)" })
end

-- For tests and :lua inspection.
M._projects = projects

return M
