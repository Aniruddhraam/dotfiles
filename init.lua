-- =========================================================================
-- init.lua: single-file Neovim configuration (Neovim 0.13+, lazy.nvim)
--
--   0. Startup tuning and PATH setup
--   1. Plugin manager bootstrap
--   2. Plugin specifications
--   3. LSP servers
--   4. Core editor settings, autocmds, file/layout guards, and treesitter highlighting
--   5. Commands and keymaps (navigation, selection, clipboard)
--   6. VS Code-style copy, cut, and paste
--   7. Terminals (lua/terminals.lua, lazygit)
-- =========================================================================

-- =========================================================================
-- 0. STARTUP TUNING AND PATH SETUP
-- =========================================================================
-- Pause the garbage collector while modules load, so no GC sweeps run during startup.
if collectgarbage then
  collectgarbage("stop")
end

-- Cache compiled Lua bytecode so subsequent launches start faster.
if vim.loader then
  vim.loader.enable()
end

-- Resume the garbage collector once the lazy plugins have finished loading, with a tighter GC
-- pause so LuaJIT RSS stays lean with smaller incremental sweeps.
vim.api.nvim_create_autocmd("User", {
  pattern = "VeryLazy",
  once = true,
  callback = function()
    if collectgarbage then
      collectgarbage("restart")
      collectgarbage("setpause", 130)
    end
  end,
})

-- Memoize vim.version(): the running Neovim binary's version never changes mid-session, yet
-- vim.version() costs ~0.6 ms per call and some plugins (e.g. nvim-highlight-colors) invoke it on
-- every scroll/edit inside an LSP loop. Preserve every field (including api_level/api_compatible/
-- api_prerelease) and its metatable, returning a shallow copy so callers cannot mutate the cache.
do
  local v_mt = getmetatable(vim.version)
  if v_mt and v_mt.__call then
    local orig_call, cached_ver, cached_mt = v_mt.__call, nil, nil
    v_mt.__call = function(self)
      if not cached_ver then
        cached_ver = orig_call(self)
        cached_mt = getmetatable(cached_ver)
      end
      local copy = {}
      for k, v in pairs(cached_ver) do copy[k] = v end
      return cached_mt and setmetatable(copy, cached_mt) or copy
    end
  end
end

-- Disable bundled plugins this config does not use: archive handlers, tutor, netrw, dir, matchit,
-- and matchparen. Only flags that Neovim 0.13's runtime checks are set: zipPlugin.vim was replaced
-- by zip.lua (`loaded_nvim_zip_plugin`), and dir.lua (`loaded_nvim_dir_plugin`) would otherwise
-- intercept directory buffers ahead of Snacks Explorer.
vim.g.loaded_gzip = 1
vim.g.loaded_nvim_zip_plugin = 1
vim.g.loaded_nvim_dir_plugin = 1
vim.g.loaded_tar = 1
vim.g.loaded_tarPlugin = 1
vim.g.loaded_tutor_mode_plugin = 1
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
vim.g.loaded_matchit = 1
vim.g.loaded_matchparen = 1

-- Prepend per-user tool directories (local bin, Go, Cargo, pnpm, and on Windows npm/scoop) to PATH
-- when they exist, so tools installed there are found by the LSP and formatter integrations.
local is_win = vim.fn.has("win32") == 1
local path_sep = is_win and ";" or ":"
local extra_paths = {
  vim.fn.expand("~/.local/bin"),
  vim.fn.expand("~/go/bin"),
  vim.fn.expand("~/.cargo/bin"),
  vim.fn.expand("~/.local/share/pnpm/bin"),
}
if is_win then
  extra_paths[#extra_paths + 1] = vim.fn.expand("~/AppData/Roaming/npm")
  extra_paths[#extra_paths + 1] = vim.fn.expand("~/scoop/shims")
end
for _, p in ipairs(extra_paths) do
  local st = vim.uv.fs_stat(p)
  if st and st.type == "directory" and not string.find(vim.env.PATH, p, 1, true) then
    vim.env.PATH = p .. path_sep .. vim.env.PATH
  end
end

-- =========================================================================
-- 1. PLUGIN MANAGER BOOTSTRAP (lazy.nvim)
-- =========================================================================
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
-- Clone lazy.nvim (stable branch) on first launch.
if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({ "git", "clone", "--filter=blob:none", "https://github.com/folke/lazy.nvim.git", "--branch=stable", lazypath })
end
vim.opt.rtp:prepend(lazypath)

-- The leader must be set before lazy.nvim registers any plugin keymaps.
vim.g.mapleader = " "

-- =========================================================================
-- 2. PLUGIN SPECIFICATIONS
-- =========================================================================
require("lazy").setup({

  -- Colorscheme: TokyoNight "night" with a pure-black OLED palette and a transparent background
  {
    "folke/tokyonight.nvim",
    lazy = false,
    priority = 1000,
    config = function()
      require("tokyonight").setup({
        style = "night",
        transparent = true,
        terminal_colors = true,
        styles = {
          comments = { italic = true },
          keywords = { italic = true },
          functions = { bold = true },
          variables = {},
          sidebars = "transparent",
          floats = "transparent",
        },
        on_colors = function(colors)
          colors.bg = "#000000"
          colors.bg_dark = "#000000"
          colors.bg_float = "#000000"
          colors.bg_sidebar = "#000000"
          colors.bg_statusline = "#000000"
          colors.bg_popup = "#000000"
          colors.bg_search = "#3d59a1"
          colors.bg_visual = "#283457"
          colors.black = "#000000"
        end,
        on_highlights = function(hl, c)
          -- Functions and methods
          hl["@function"] = { fg = c.blue, bold = true }
          hl["@function.call"] = { fg = c.blue, bold = true }
          hl["@lsp.type.function"] = { fg = c.blue, bold = true }

          hl["@method"] = { fg = c.cyan, italic = true }
          hl["@method.call"] = { fg = c.cyan, italic = true }
          hl["@function.method"] = { fg = c.cyan, italic = true }
          hl["@lsp.type.method"] = { fg = c.cyan, italic = true }

          -- Variables and properties
          hl["@variable"] = { fg = c.fg }
          hl["@lsp.type.variable"] = { fg = c.fg }
          hl["@property"] = { fg = c.teal }
          hl["@lsp.type.property"] = { fg = c.teal }

          -- Modules and types
          hl["@module"] = { fg = c.orange }
          hl["@namespace"] = { fg = c.orange }
          hl["@lsp.type.namespace"] = { fg = c.orange }
          hl["@type"] = { fg = c.magenta }
          hl["@lsp.type.type"] = { fg = c.magenta }
          hl["@type.builtin"] = { fg = c.magenta, italic = true }

          -- Parameters and constants
          hl["@variable.parameter"] = { fg = c.yellow }
          hl["@lsp.type.parameter"] = { fg = c.yellow }

          hl["@constant"] = { fg = c.orange, bold = true }
          hl["@constant.builtin"] = { fg = c.orange, italic = true }
          hl["@boolean"] = { fg = c.orange }

          -- Constructors and operators
          hl["@constructor"] = { fg = c.magenta, bold = true }
          hl["@function.method.call"] = { fg = c.cyan, italic = true }

          hl["@operator"] = { fg = c.blue5 }
          hl["@string.escape"] = { fg = c.magenta }
          hl["@variable.member"] = { fg = c.teal }

          -- Transparent backgrounds, matching the Ghostty window opacity, over the pure-black
          -- palette
          hl.Normal = { bg = "NONE", ctermbg = "NONE" }
          hl.NormalNC = { bg = "NONE", ctermbg = "NONE" }
          hl.NormalFloat = { bg = "NONE", ctermbg = "NONE" }
          hl.FloatBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.FloatTitle = { fg = c.blue, bg = "NONE", bold = true }
          hl.FloatFooter = { fg = c.dark5 or c.comment, bg = "NONE" }

          -- Gutters, folds, and message area
          hl.SignColumn = { bg = "NONE" }
          hl.SignColumnSB = { bg = "NONE" }
          hl.LineNr = { fg = c.dark5 or "#444b6a", bg = "NONE" }
          hl.CursorLineNr = { fg = c.yellow, bg = "NONE", bold = true }
          hl.FoldColumn = { bg = "NONE" }
          hl.Folded = { bg = "NONE", fg = c.comment }
          hl.EndOfBuffer = { fg = "#000000", bg = "NONE" }
          hl.MsgArea = { bg = "NONE" }

          -- Window separators and bars
          hl.WinSeparator = { fg = "#292e42", bg = "NONE" }
          hl.VertSplit = { fg = "#292e42", bg = "NONE" }
          hl.WinBar = { bg = "NONE" }
          hl.WinBarNC = { bg = "NONE" }

          hl.StatusLine = { bg = "NONE" }
          hl.StatusLineNC = { bg = "NONE" }
          hl.TabLine = { bg = "NONE" }
          hl.TabLineFill = { bg = "NONE" }
          hl.TabLineSel = { bg = "NONE" }

          -- Sidebars (snacks explorer, aerial)
          hl.SnacksNormal = { bg = "NONE" }
          hl.SnacksNormalNC = { bg = "NONE" }
          hl.SnacksWinSeparator = { fg = "#292e42", bg = "NONE" }
          hl.SnacksEndOfBuffer = { fg = "NONE", bg = "NONE" }
          hl.SnacksPicker = { bg = "NONE" }
          hl.SnacksPickerList = { bg = "NONE" }
          hl.SnacksPickerListCursorLine = { bg = "#292e42" }
          hl.SnacksPickerBox = { bg = "NONE" }
          hl.SnacksPickerInput = { bg = "NONE" }
          hl.SnacksPickerBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.SnacksPickerTitle = { fg = c.blue, bg = "NONE", bold = true }
          hl.SnacksPickerInputBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.SnacksPickerInputTitle = { fg = c.blue, bg = "NONE", bold = true }
          hl.SnacksPickerBoxTitle = { fg = c.blue, bg = "NONE", bold = true }
          hl.SnacksPickerPreview = { bg = "NONE" }
          hl.SnacksPickerPreviewBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.SnacksPickerPreviewTitle = { fg = c.magenta, bg = "NONE", bold = true }
          hl.SnacksPickerTree = { fg = c.fg_gutter }
          hl.SnacksPickerDirectory = { fg = c.blue }
          hl.SnacksExplorerRoot = { fg = c.blue, bold = true }
          hl.SnacksExplorerOpened = { bg = c.bg_highlight }
          hl.SnacksExplorerSpecial = { fg = c.purple, underline = true }
          hl.SnacksExplorerSymlink = { fg = c.blue }
          hl.SnacksExplorerCopied = { link = "SpellRare" }
          hl.SnacksExplorerCut = { link = "SpellBad" }
          hl.SnacksPickerGitStatusModified = { fg = c.git.change }
          hl.SnacksPickerGitStatusAdded = { fg = c.git.add }
          hl.SnacksPickerGitStatusUntracked = { fg = c.git.add }
          hl.SnacksPickerGitStatusDeleted = { fg = c.git.delete }
          hl.SnacksPickerGitStatusIgnored = { fg = c.comment, italic = true }
          hl.SnacksPickerGitStatusStaged = { fg = c.orange }
          hl.SnacksPickerGitStatusUnmerged = { fg = c.orange }
          hl.SnacksPickerGitStatusRenamed = { fg = c.cyan }
          hl.SnacksPickerGitStatusCopied = { fg = c.cyan }

          hl.AerialNormal = { bg = "NONE" }
          hl.AerialNormalNC = { bg = "NONE" }
          hl.AerialLine = { bg = "#1f2335" }

          -- fzf-lua
          hl.FzfLuaNormal = { bg = "NONE" }
          hl.FzfLuaBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.FzfLuaTitle = { fg = c.blue, bg = "NONE", bold = true }
          hl.FzfLuaBackdrop = { bg = "NONE" }
          hl.FzfLuaPreviewNormal = { bg = "NONE" }
          hl.FzfLuaPreviewBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.FzfLuaPreviewTitle = { fg = c.magenta, bg = "NONE", bold = true }
          hl.FzfLuaCursor = { fg = c.bg, bg = c.fg }
          hl.FzfLuaCursorLine = { bg = "#283457" }
          hl.FzfLuaSearch = { fg = c.blue, bg = "NONE", bold = true }

          -- blink.cmp
          hl.BlinkCmpMenu = { bg = "NONE" }
          hl.BlinkCmpMenuBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.BlinkCmpDoc = { bg = "NONE" }
          hl.BlinkCmpDocBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }
          hl.BlinkCmpSignatureHelp = { bg = "NONE" }
          hl.BlinkCmpSignatureHelpBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }

          -- which-key
          hl.WhichKey = { bg = "NONE" }
          hl.WhichKeyNormal = { bg = "NONE" }
          hl.WhichKeyBorder = { fg = c.border_highlight or c.blue, bg = "NONE" }

          -- noice
          hl.NoiceCmdlinePopup = { bg = "NONE" }
          hl.NoiceCmdlinePopupBorder = { fg = c.blue, bg = "NONE" }
          hl.NoiceCmdline = { bg = "NONE" }
          hl.NoicePopup = { bg = "NONE" }
          hl.NoicePopupBorder = { fg = c.blue, bg = "NONE" }

          -- Popup menu
          hl.Pmenu = { bg = "NONE" }
          hl.PmenuSel = { bg = "#283457" }
          hl.PmenuSbar = { bg = "NONE" }
          hl.PmenuThumb = { bg = "#444b6a" }

          -- trouble
          hl.TroubleNormal = { bg = "NONE" }
          hl.TroubleNormalNC = { bg = "NONE" }
        end,
      })
      vim.cmd[[colorscheme tokyonight]]
    end,
  },

  -- Dashboard (alpha) with project and session shortcuts
  {
    "goolord/alpha-nvim",
    lazy = false,
    priority = 900,
    dependencies = { 'nvim-tree/nvim-web-devicons' },
    config = function()
      local alpha = require("alpha")
      local dashboard = require("alpha.themes.dashboard")

      local logo = {
          [[    _  __                  _                ]],
          [[   / |/ /__  ___ _  __ __  (_) __ _         ]],
          [[  /    / -_)/ _ \ |/ // / / / /  ' \        ]],
          [[ /_/|_/\__/ \___/___/ \_,_//_/ /_/_/_/      ]],
          [[                                            ]],
          [[            Welcome, AniruddhRaam.          ]],
      }

      dashboard.section.header.val = {}
      for _ = 1, #logo do table.insert(dashboard.section.header.val, "") end

      local info_section = {
          type = "text",
          val = { "" },
          opts = { position = "center", hl = "Keyword" }
      }

      --- Point the global cwd back at the active project's root. auto-session derives the session
      --- name from the cwd, so this must run before a save: a `pre_save` hook is too late because
      --- the name is already fixed by then.
      ---@return boolean pinned Whether the cwd was reset to a valid project root
      _G.Pin_Project_Root = function()
        local root = _G._project_root
        if not root or vim.fn.isdirectory(root) ~= 1 then return false end
        vim.cmd("cd " .. vim.fn.fnameescape(root))
        return true
      end

      --- Check whether any listed buffer is a real file (not a directory, scratch, or plugin
      --- buffer).
      ---@return boolean
      _G.Has_Session_Files = function()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          local name = vim.api.nvim_buf_get_name(buf)
          if vim.bo[buf].buflisted and vim.bo[buf].buftype == "" and name ~= "" and vim.fn.isdirectory(name) == 0 then
            return true
          end
        end
        return false
      end

      --- Save the active project's session under its own root, then tear the project down.
      _G.Close_Project = function()
        -- Aerial loads on first use, so there is nothing to close until it has been loaded.
        -- Requiring it here would load it just to close nothing.
        if package.loaded["aerial"] then pcall(function() require("aerial").close() end) end
        if _G.Explorer_Close then _G.Explorer_Close() end
        vim.cmd("silent! wall") -- Save modified buffers before the session is written.
        -- Name the session explicitly after the project root, so it cannot depend on a stale cwd.
        local root = _G.Pin_Project_Root() and _G._project_root or nil
        -- Save only when this instance holds the project's state: its session was restored here, or
        -- files were opened. Opening through Browse Dirs, Open Project in Tree, or `nvim .`
        -- restores nothing, so saving then would replace the stored tabs with an empty workspace.
        if vim.v.this_session ~= "" or _G.Has_Session_Files() then
          require("auto-session").save_session(root)
        end
        -- Delete buffers before stopping LSP servers: each bdelete sends didClose, and texlab exits
        -- with code 1 on any message that arrives after it has received `shutdown`.
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted then
            vim.cmd("bdelete! " .. bufnr)
          end
        end
        -- Stop LSP servers when leaving a project. Remove this loop to keep them running.
        for _, client in ipairs(vim.lsp.get_clients()) do client:stop() end
        -- Clear the session name so the next project does not overwrite this one.
        vim.v.this_session = ""
        _G._project_root = nil
        -- Leave the old project's directory so the explorer does not reopen on a stale root.
        vim.cmd("cd " .. vim.fn.fnameescape(vim.fn.expand("~")))
      end

      --- Open a project directory in the file explorer and focus the main code window.
      ---@param dir string Project directory (a file path falls back to its parent directory)
      _G.Open_Project_Directory = function(dir)
        if not dir or dir == "" then return end
        dir = vim.fn.expand(dir)
        if vim.fn.isdirectory(dir) ~= 1 then
          dir = vim.fn.fnamemodify(dir, ":h")
        end
        if vim.fn.isdirectory(dir) ~= 1 then return end

        -- Switching away from an open project: save and close it first, so its buffers and session
        -- state cannot leak into the new project's session.
        if _G._project_root and vim.fs.normalize(dir) ~= _G._project_root then
          _G.Close_Project()
        end

        vim.v.this_session = ""
        vim.cmd("cd " .. vim.fn.fnameescape(dir))
        -- Read the root back from the cwd. That is the canonical form auto-session names sessions
        -- after (no trailing slash, unlike fd's "dir/"), so the session name and its saved `cd`
        -- always agree.
        _G._project_root = vim.fn.getcwd(-1, -1)

        -- 1. Focus the main code window, replacing the alpha dashboard with a fresh buffer first
        -- so statusline/tabline bars and the explorer's main-window reference initialize cleanly.
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(win) then
            local buf = vim.api.nvim_win_get_buf(win)
            local ft = vim.bo[buf].filetype
            local cfg = vim.api.nvim_win_get_config(win)
            if cfg.relative == "" and not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) and ft ~= "aerial" and ft ~= "terminals" and ft ~= "trouble" then
              vim.api.nvim_set_current_win(win)
              if ft == "alpha" then
                local scratch = vim.api.nvim_create_buf(true, false)
                vim.api.nvim_win_set_buf(win, scratch)
                pcall(vim.api.nvim_buf_delete, buf, { force = true })
              end
              break
            end
          end
        end

        -- 2. Open the file explorer at the new root without focusing it.
        if _G.Explorer_Open then
          _G.Explorer_Open({ cwd = _G._project_root, focus = false })
        end
      end

      --- Pick a saved project or session and open it directly in the file explorer.
      _G.Open_Project_In_Tree = function()
        local status_ok, fzf = pcall(require, "fzf-lua")
        if not status_ok then return end
        local projects_set = {}
        local projects = {}

        local function add_project(dir)
          if dir and dir ~= "" and not projects_set[dir] and vim.fn.isdirectory(dir) == 1 then
            projects_set[dir] = true
            table.insert(projects, dir)
          end
        end

        -- 1. Legacy project.nvim history (only if that data still exists on disk).
        local p_ok, p_history = pcall(require, "project_nvim.utils.history")
        if p_ok and p_history.get_recent_projects then
          for _, p in ipairs(p_history.get_recent_projects()) do add_project(p) end
        else
          local h_file = vim.fn.stdpath("data") .. "/project_nvim/project_history"
          if vim.fn.filereadable(h_file) == 1 then
            local f = io.open(h_file, "r")
            if f then
              for line in f:lines() do add_project(vim.trim(line)) end
              f:close()
            end
          end
        end

        -- 2. Projects recovered from auto-session's saved session files (names are percent-encoded
        -- paths).
        local as_ok, auto_session = pcall(require, "auto-session")
        if as_ok then
          local root_dir = auto_session.get_root_dir()
          local session_files = vim.fn.glob(root_dir .. "*.vim", false, true)
          for _, s_file in ipairs(session_files) do
            local fname = vim.fn.fnamemodify(s_file, ":t:r")
            local decoded = fname:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
            add_project(decoded)
          end
        end

        if #projects == 0 then
          vim.notify("No recent projects found", vim.log.levels.INFO, { title = "Projects" })
          return
        end

        fzf.fzf_exec(projects, {
          prompt = "Projects> ",
          -- Project names commonly use CamelCase; keep their picker case-insensitive even when
          -- fzf's global options request smart- or case-sensitive matching.
          fzf_opts = { ["--ignore-case"] = true },
          actions = {
            ["default"] = function(selected)
              if selected and selected[1] then _G.Open_Project_Directory(selected[1]) end
            end,
            ["ctrl-e"] = function(selected)
              if selected and selected[1] then _G.Open_Project_Directory(selected[1]) end
            end,
          }
        })
      end

      --- Open the session picker to restore a saved session with its full tab and buffer layout.
      _G.Search_Sessions = function()
        local status_ok, as = pcall(require, "auto-session")
        if not status_ok then return end
        local s_ok, as_picker = pcall(require, "auto-session.pickers.fzf")
        if s_ok and as_picker.open_session_picker and as_picker.is_available() then
          -- auto-session builds its own fzf-lua picker and takes no fzf options, so add
          -- --ignore-case to the one fzf_exec call it makes. Session names are paths, often CamelCase.
          local fzf = require("fzf-lua")
          local orig = fzf.fzf_exec
          fzf.fzf_exec = function(contents, opts)
            opts = opts or {}
            opts.fzf_opts = vim.tbl_extend("force", opts.fzf_opts or {}, { ["--ignore-case"] = true })
            return orig(contents, opts)
          end
          local ok, err = pcall(as_picker.open_session_picker)
          fzf.fzf_exec = orig
          if not ok then vim.notify(tostring(err), vim.log.levels.ERROR, { title = "Sessions" }) end
        else
          vim.cmd("AutoSession search")
        end
      end

      --- Browse directories under the home directory with fzf-lua (fd-backed, up to 5 levels deep).
      _G.Fzf_Browse_Dirs = function()
        local status_ok, fzf = pcall(require, "fzf-lua")
        if not status_ok then return end
        local root_dir = vim.fn.expand("~")
        local fd_cmd = string.format(
          'fd --color=never --type d --max-depth 5 --hidden --exclude .git --exclude node_modules --exclude .venv --exclude target --exclude .cache --exclude .local --exclude .cargo --exclude .rustup --exclude AppData . "%s"',
          root_dir
        )

        local function on_dir_selected(selected)
          if selected and selected[1] then
            _G.Open_Project_Directory(selected[1])
          end
        end

        fzf.fzf_exec(fd_cmd, {
          prompt = "Browse Directories (Root)> ",
          cwd = root_dir,
          actions = {
            ["default"] = on_dir_selected,
            ["ctrl-o"] = on_dir_selected,
            ["ctrl-e"] = on_dir_selected,
          },
        })
      end

      -- Dashboard buttons
      dashboard.section.buttons.val = {
          dashboard.button("f", "  Find file", "<cmd>FzfLua files<CR>"),
          dashboard.button("d", "󰉖  Browse Dirs", "<cmd>lua _G.Fzf_Browse_Dirs()<CR>"),
          dashboard.button("e", "󰙅  Open Project in Tree", "<cmd>lua _G.Open_Project_In_Tree()<CR>"),
          dashboard.button("r", "  Recent files", "<cmd>FzfLua oldfiles<CR>"),
          dashboard.button("p", "󰏋  Active Projects (Restore Tabs)", "<cmd>lua _G.Search_Sessions()<CR>"),
          dashboard.button("q", "󰅙  Quit NVIM", ":qa<CR>"),
      }

      dashboard.config.layout = {
          { type = "padding", val = function() return math.floor(vim.o.lines * 0.25) end },
          dashboard.section.header,
          { type = "padding", val = 2 },
          info_section,
          { type = "padding", val = function() return math.floor(vim.o.lines * 0.25) end },
          dashboard.section.buttons,
          { type = "padding", val = 1 },
      }

      alpha.setup(dashboard.opts)

      -- Silence accidental keystrokes on the dashboard, which would raise "E21: Cannot make
      -- changes, 'modifiable' is off".
      local function setup_alpha_key_handler(bufnr)
        bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
        local preserve_keys = {
          ["j"] = true, ["k"] = true, ["h"] = true, ["l"] = true,
          ["<Up>"] = true, ["<Down>"] = true, ["<Left>"] = true, ["<Right>"] = true,
          ["<CR>"] = true, ["<Tab>"] = true, ["<S-Tab>"] = true,
          ["<Esc>"] = true, [":"] = true, [" "] = true, ["?"] = true,
        }

        -- Keep the shortcuts configured on the dashboard buttons.
        for _, button in ipairs(dashboard.section.buttons.val or {}) do
          if button.opts and button.opts.shortcut then
            local sc = button.opts.shortcut:match("%s*(%S+)%s*")
            if sc then preserve_keys[sc] = true end
          end
        end

        if vim.g.mapleader then
          preserve_keys[vim.g.mapleader] = true
        end

        local keys_to_nop = {
          "i", "I", "a", "A", "o", "O", "s", "S", "c", "C", "r", "R", "u", "U",
          "x", "X", "d", "D", "p", "P", "y", "Y", "~", "J", "g", "G", "v", "V",
          "<C-v>", "<C-a>", "<C-x>", "<C-r>", "<BS>", "<Del>", "<Insert>",
          "<", ">", "=", ".",
        }
        for b = 32, 126 do
          table.insert(keys_to_nop, string.char(b))
        end

        for _, k in ipairs(keys_to_nop) do
          if not preserve_keys[k] then
            pcall(vim.keymap.set, { "n", "v" }, k, "<Nop>", { buf = bufnr, silent = true, nowait = true })
          end
        end
      end

      vim.api.nvim_create_autocmd("FileType", {
        pattern = "alpha",
        callback = function(args)
          setup_alpha_key_handler(args.buf)
        end,
      })

      -- Reuse a single libuv timer for the dashboard typewriter + clock instead of allocating a
      -- fresh vim.defer_fn timer 83 times/sec, and sleep during pauses instead of busy-polling.
      local alpha_timer = nil
      local function stop_alpha_timer()
        if alpha_timer then
          pcall(alpha_timer.stop, alpha_timer)
          if not alpha_timer:is_closing() then pcall(alpha_timer.close, alpha_timer) end
          alpha_timer = nil
        end
      end

      vim.api.nvim_create_autocmd("User", {
          pattern = "AlphaClosed",
          callback = stop_alpha_timer,
      })

      vim.api.nvim_create_autocmd("User", {
          pattern = "AlphaReady",
          callback = function()
              stop_alpha_timer()
              setup_alpha_key_handler(vim.api.nvim_get_current_buf())
              vim.b.miniindentscope_disable = true
              for i = 1, #logo do dashboard.section.header.val[i] = "" end
              local row, col, pause_until = 1, 1, 0
              local info_typed, info_col = false, 1
              local timer = assert(vim.uv.new_timer())
              alpha_timer = timer

              local function get_datetime() return os.date("%A, %d-%m-%Y  |  %H:%M:%S") end

              local function draw_frame()
                  if alpha_timer ~= timer or vim.bo.filetype ~= "alpha" then
                      stop_alpha_timer()
                      return
                  end
                  local now = vim.uv.now()
                  local needs_redraw = false

                  if pause_until > 0 then
                      if now >= pause_until then
                          pause_until = 0
                          for i = 1, #logo do dashboard.section.header.val[i] = "" end
                          row, col, needs_redraw = 1, 1, true
                      end
                  elseif row <= #logo then
                      local target_line = logo[row]
                      col = col + 1
                      if col > #target_line then col = #target_line end
                      dashboard.section.header.val[row] = target_line:sub(1, col)
                      needs_redraw = true
                      if col >= #target_line then
                          row, col = row + 1, 1
                          if row > #logo then pause_until = now + 720 end
                      end
                  end

                  local current_info = get_datetime()
                  if not info_typed then
                      info_col = info_col + 1
                      if info_col >= #current_info then
                          info_col, info_typed = #current_info, true
                      end
                      info_section.val[1] = current_info:sub(1, info_col)
                      needs_redraw = true
                  elseif info_section.val[1] ~= current_info then
                      info_section.val[1] = current_info
                      needs_redraw = true
                  end

                  if needs_redraw then pcall(vim.cmd.AlphaRedraw) end

                  -- Type at 60 FPS (16 ms); during the logo pause sleep directly until either the
                  -- pause ends or the clock's next whole-second boundary (max ~1-2 wakeups vs 60).
                  local delay = 16
                  if pause_until > 0 and info_typed then
                      local remaining = math.max(16, pause_until - now)
                      local sec_rem = 1000 - (now % 1000)
                      delay = math.min(remaining, math.max(16, sec_rem))
                  end
                  timer:start(delay, 0, vim.schedule_wrap(draw_frame))
              end
              draw_frame()
          end,
      })

      -- Keep the dashboard clean: no statusline or tab bar while it is the only thing on screen
      -- (sidebars aside). They come back once it closes or a file opens beside it, as the file
      -- explorer does when it cannot reuse the dashboard window. lualine and bufferline load later
      -- (VeryLazy) and switch their bars back on, so a non-zero value seen while the dashboard is
      -- up is the one to restore.
      local saved_bars = nil
      local function sync_dashboard_bars()
        local has_dashboard, has_file = false, false
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.bo[buf].filetype == "alpha" then
            has_dashboard = true
          elseif vim.bo[buf].buftype == "" and vim.api.nvim_win_get_config(win).relative == "" then
            has_file = true
          end
        end
        if has_dashboard and not has_file then
          saved_bars = saved_bars or {}
          if vim.o.laststatus ~= 0 then saved_bars.laststatus = vim.o.laststatus end
          if vim.o.showtabline ~= 0 then saved_bars.showtabline = vim.o.showtabline end
          vim.o.laststatus, vim.o.showtabline = 0, 0
        elseif saved_bars then
          -- Leave a bar alone if something else changed it while the dashboard was up.
          if saved_bars.laststatus and vim.o.laststatus == 0 then vim.o.laststatus = saved_bars.laststatus end
          if saved_bars.showtabline and vim.o.showtabline == 0 then vim.o.showtabline = saved_bars.showtabline end
          saved_bars = nil
          local picker = _G.Explorer_Get and _G.Explorer_Get()
          if picker and picker.layout and picker.layout:valid() then
            pcall(function() picker.layout:update() end)
          end
        end
      end

      vim.api.nvim_create_autocmd("User", {
        pattern = "AlphaReady",
        callback = function()
          -- Closing the last file (as <leader>h does before opening the dashboard) leaves an empty,
          -- hidden [No Name] buffer, which would linger in the tab bar. Wipe it, unless the file
          -- explorer or Aerial is open: the layout guard would react to the deletion by closing
          -- Aerial or opening a new empty split beside the explorer.
          local has_sidebar = false
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
            if (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) or ft == "aerial" then has_sidebar = true end
          end
          if not has_sidebar then
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
              if vim.bo[buf].buflisted and vim.bo[buf].buftype == "" and not vim.bo[buf].modified
                  and vim.api.nvim_buf_get_name(buf) == "" and #vim.fn.win_findbuf(buf) == 0
                  and vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "" then
                pcall(vim.api.nvim_buf_delete, buf, {})
              end
            end
          end
          sync_dashboard_bars()
        end,
      })
      -- Scheduled, so the dashboard buffer is gone and the plugins (or lualine's ColorScheme
      -- re-setup) have finished setting their bars before the check runs.
      vim.api.nvim_create_autocmd("User", {
        pattern = { "AlphaClosed", "VeryLazy" },
        callback = function() vim.schedule(sync_dashboard_bars) end,
      })
      vim.api.nvim_create_autocmd({ "BufWinEnter", "WinClosed", "TabEnter", "ColorScheme" }, {
        callback = function()
          if not saved_bars and vim.bo.filetype ~= "alpha" then return end
          vim.schedule(sync_dashboard_bars)
        end,
      })
    end
  },

  -- Session management (auto-session): saves and restores tabs and buffers per project
  {
    "rmagatti/auto-session",
    event = "VeryLazy",
    cmd = { "AutoSession", "SessionSave", "SessionRestore", "SessionDelete", "SessionSearch" },
    config = function()
      local function clean_unnamed_buffers()
        -- Collect every buffer shown in any window, normal or floating.
        local visible_bufs = {}
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(win) then
            local b = vim.api.nvim_win_get_buf(win)
            visible_bufs[b] = true
          end
        end

        -- 1. Wipe orphaned, listed placeholder buffers: empty ones, alpha, and directory buffers.
        --    Never delete unlisted, plugin, nui, or floating buffers.
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_valid(bufnr) then
            local name = vim.api.nvim_buf_get_name(bufnr)
            local bt = vim.bo[bufnr].buftype
            local ft = vim.bo[bufnr].filetype
            local modified = vim.bo[bufnr].modified
            local listed = vim.bo[bufnr].buflisted
            local line_count = vim.api.nvim_buf_line_count(bufnr)
            local is_empty = (line_count <= 1 and (vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] or "") == "")

            -- Target the alpha dashboard buffer, or an empty unnamed listed buffer created during
            -- startup.
            if ft == "alpha" then
              pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
            elseif listed and name == "" and bt == "" and is_empty and not modified and not visible_bufs[bufnr] then
              pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
            elseif listed and bt == "" and name ~= "" and vim.fn.isdirectory(name) == 1 then
              -- `nvim .` and `:e dir` leave the directory itself as a buffer. Saved into a session,
              -- it would reopen the root in the tree in place of the project's files.
              pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
            end
          end
        end

        -- 2. Close orphaned blank window splits.
        local file_wins = {}
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(win) then
            local cfg = vim.api.nvim_win_get_config(win)
            if cfg.relative == "" then
              local buf = vim.api.nvim_win_get_buf(win)
              local ft = vim.bo[buf].filetype
              local name = vim.api.nvim_buf_get_name(buf)
              if not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) and ft ~= "aerial" and ft ~= "terminals" and ft ~= "trouble" and ft ~= "alpha" and name ~= "" then
                table.insert(file_wins, win)
              end
            end
          end
        end

        if #file_wins > 0 then
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            if vim.api.nvim_win_is_valid(win) then
              local cfg = vim.api.nvim_win_get_config(win)
              if cfg.relative == "" then
                local buf = vim.api.nvim_win_get_buf(win)
                local ft = vim.bo[buf].filetype
                local name = vim.api.nvim_buf_get_name(buf)
                if ft == "" and name == "" and not vim.bo[buf].modified then
                  pcall(vim.api.nvim_win_close, win, true)
                end
              end
            end
          end
        end
      end

      require("auto-session").setup({
        log_level = "error",
        suppressed_dirs = { "~/", "~/Downloads", "/" },
        -- auto-session loads at VeryLazy (after VimEnter), so auto-restore cannot run. Sessions
        -- are opened from the dashboard instead.
        auto_restore = false,
        auto_save = true,
        bypass_save_filetypes = { "alpha" },
        -- Restoring wipes every buffer first. Keep nvim-notify's: wiping a notification still on
        -- screen leaves nvim-notify holding it, and an identical message (the same project
        -- restored again within its 5s) fails to merge into it with "No matching notification
        -- found to replace".
        preserve_buffer_on_restore = function(bufnr) return vim.bo[bufnr].filetype == "notify" end,
        pre_save_cmds = {
          function() if _G.Explorer_Close then _G.Explorer_Close() end end,
          -- Aerial loads on first use; its AerialClose command would load it on every save.
          function() if package.loaded["aerial"] then pcall(vim.cmd, "AerialClose") end end,
          function() pcall(vim.cmd, "Trouble close") end,
          clean_unnamed_buffers,
        },
        pre_restore_cmds = {
          clean_unnamed_buffers,
        },
        post_restore_cmds = {
          clean_unnamed_buffers,
          -- A session's name is its project directory, so trust that over the `cd` line inside the
          -- file (older saves could carry another project's cd), and re-pin the root so later saves
          -- stay consistent.
          function(session_name)
            local root = vim.fs.normalize(session_name or "")
            if vim.fn.isdirectory(root) ~= 1 then root = vim.fn.getcwd() end
            vim.cmd("cd " .. vim.fn.fnameescape(root))
            _G._project_root = vim.fn.getcwd(-1, -1)
            if _G.Explorer_Open then _G.Explorer_Open({ cwd = _G._project_root, focus = false }) end
          end,
          clean_unnamed_buffers,
        },
      })

      -- auto-session names the session from the cwd at the moment it saves (VimLeavePre goes
      -- through here), so pin the cwd to the active project's root first. Otherwise a drifted cwd
      -- could file one project's buffers under another project's name.
      local as = require("auto-session")
      local auto_save_session = as.auto_save_session
      as.auto_save_session = function(...)
        -- Same rule as Close_Project: with no session restored and no files opened (e.g. `nvim .`
        -- then quit), there is nothing of the project's here, so keep its saved session as is.
        if vim.v.this_session == "" and not _G.Has_Session_Files() then return false end
        _G.Pin_Project_Root()
        return auto_save_session(...)
      end
    end,
  },

  -- Jump navigation (flash.nvim)
  {
    "folke/flash.nvim",
    event = "VeryLazy",
    opts = { modes = { search = { enabled = true } } },
    keys = {
      { "s", mode = { "n", "x", "o" }, function() require("flash").jump() end, desc = "Flash" },
      { "S", mode = { "n", "x", "o" }, function() require("flash").treesitter() end, desc = "Flash Treesitter" },
    },
  },

  -- Code outline sidebar (aerial.nvim)
  {
    "stevearc/aerial.nvim",
    -- Loads on first use (<leader>a, which requires it, or an Aerial command) instead of at
    -- startup. Code that only closes the outline checks package.loaded first, so it never loads it.
    cmd = { "AerialToggle", "AerialOpen", "AerialOpenAll", "AerialClose", "AerialCloseAll", "AerialNext", "AerialPrev" },
    dependencies = {
       "nvim-treesitter/nvim-treesitter",
       "nvim-tree/nvim-web-devicons"
    },
    config = function()
      require("aerial").setup({
        -- Prefer LSP symbols and fall back to treesitter (covers markdown and similar).
        backends = { "lsp", "treesitter" },
        -- A single outline sidebar that follows the focused split. "window" mode would open one
        -- sidebar per split, stacking several at the right edge and squeezing the code panes.
        attach_mode = "global",
        layout = {
          max_width = { 35, 0.25 },
          width = 35,
          min_width = 30,
          default_direction = "right",
          placement = "edge",
          preserve_equality = false,
          resize_to_content = false,
        },
        on_attach = function(bufnr)
          if _G.Fix_Sidebar_Widths then
            vim.schedule(_G.Fix_Sidebar_Widths)
          end
        end,
        -- Never open automatically: <leader>a toggles the outline.
        open_automatic = false,
        filter_kind = {
          _ = {
            "Class", "Constructor", "Enum", "Function", "Interface",
            "Module", "Method", "Struct", "Variable", "Constant",
            "Field", "Property", "TypeParameter",
          },
          markdown = false,
          help = false,
          tex = false,
          latex = false,
          plaintex = false,
        },
        icons = {
          Class = "󰠱 ", Function = "󰊕 ", Method = "󰆧 ",
          Struct = "󰙅 ", Interface = " ", Module = "󰏗 ",
          Variable = "󰀫 ", Constant = "󰏿 ", Field = "󰜢 ",
          Property = "󰖷 ", TypeParameter = "󰗴 ",
          String = "󰅳 ", File = "󰈙 ", Package = "󰏖 ",
          Namespace = "󰌗 ", Array = "󰅪 ", Object = "󰅩 ",
          Key = "󰌋 ", Number = "󰎠 ", Boolean = "󰨙 ",
        },
        show_guides = true,
        guides = {
          mid_item = "├─ ",
          last_item = "└─ ",
          nested_top = "│  ",
          whitespace = "   ",
        },
        -- Highlight and scroll to the current symbol as the cursor moves.
        highlight_on_hover = true,
        autojump = true,
        close_on_select = false,
        -- Keymaps inside the aerial window.
        keymaps = {
          ["<CR>"] = "actions.tree_toggle", -- Collapse or expand the node.
          ["o"] = "actions.jump", -- Jump to the symbol.
          ["?"] = false, -- `?` opens the shortcuts sheet; help stays on `g?`.
        },
      })
    end
  },

  -- Fuzzy finder (fzf-lua)
  {
    "ibhagwan/fzf-lua",
    -- Loads on first use (a picker key or :FzfLua) instead of at startup. Its config registers it
    -- as the vim.ui.select picker, so until then a stub loads it on the first select call.
    cmd = "FzfLua",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    init = function()
      local builtin_select = vim.ui.select
      vim.ui.select = function(...)
        local current = vim.ui.select
        require("lazy").load({ plugins = { "fzf-lua" } })
        -- If loading did not replace vim.ui.select (fzf-lua failed to load), use the built-in
        -- picker instead of going round through the stub again.
        if vim.ui.select == current then return builtin_select(...) end
        return vim.ui.select(...)
      end
    end,
    config = function()
      local fzf = require("fzf-lua")

      fzf.setup({
        winopts = {
          border = "rounded",
          preview = {
            border = "rounded",
            layout = "flex",
            horizontal = "right:50%",
          },
        },
        keymap = {
          builtin = {
            ["<Esc>"] = "hide",
            ["<M-u>"] = "hide",
            ["<M-U>"] = "hide",
            ["<M-j>"] = "down",
            ["<M-k>"] = "up",
            ["<M-h>"] = "preview-down",
            ["<M-l>"] = "preview-up",
          },
          fzf = {
            ["alt-j"] = "down",
            ["alt-k"] = "up",
            ["alt-h"] = "backward-char",
            ["alt-l"] = "forward-char",
            ["alt-w"] = "forward-word",
            ["alt-b"] = "backward-word",
            ["alt-u"] = "abort",
            ["alt-U"] = "abort",
            ["ctrl-j"] = "down",
            ["ctrl-k"] = "up",
            ["ctrl-u"] = "unix-line-discard",
            ["esc"] = "abort",
          },
        },
        files = {
          fd_opts = "--color=never --type f --hidden --follow --exclude .git --exclude node_modules --exclude .venv --exclude target",
        },
        grep = {
          rg_opts = "--column --line-number --no-heading --color=always --smart-case --max-columns=4096 -e",
        },
        fzf_opts = {
          ["--layout"] = "reverse",
          ["--marker"] = "●",
          ["--bind"] = "alt-j:down,alt-k:up,alt-h:backward-char,alt-l:forward-char,alt-u:abort,alt-w:forward-word,alt-b:backward-word,ctrl-j:down,ctrl-k:up",
        },
      })

      fzf.register_ui_select()
    end,
  },

  -- File explorer (snacks.nvim)
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    dependencies = { "nvim-tree/nvim-web-devicons" },
    config = function()
      local is_win = vim.fn.has("win32") == 1
      local explorer_filetypes = {
        snacks_layout_box = true,
        snacks_picker_list = true,
        snacks_picker_input = true,
        snacks_picker_preview = true,
      }

      --- Check whether a filetype belongs to the Snacks explorer layout.
      ---@param ft? string
      ---@return boolean
      local function is_explorer_ft(ft)
        return ft ~= nil and explorer_filetypes[ft] == true
      end
      _G.Is_Explorer_Ft = is_explorer_ft

      --- Return the active Snacks explorer picker on the current tab, if open.
      ---@return snacks.Picker?
      local function get_explorer()
        if not package.loaded["snacks"] then return nil end
        local ok, pickers = pcall(function() return Snacks.picker.get({ source = "explorer" }) end)
        return ok and pickers and pickers[1] or nil
      end
      _G.Explorer_Get = get_explorer

      --- Check whether a window is a normal code pane (not a sidebar, terminal, dashboard, or float).
      ---@param win? integer
      ---@return boolean
      local function is_normal_code_win(win)
        if not win or not vim.api.nvim_win_is_valid(win) then return false end
        if vim.api.nvim_win_get_config(win).relative ~= "" then return false end
        local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
        return not is_explorer_ft(ft) and ft ~= "aerial" and ft ~= "terminals" and ft ~= "trouble" and ft ~= "alpha"
      end

      --- Close all open Snacks explorer pickers synchronously so session saves and dashboard
      --- transitions never see a lingering sidebar split.
      local function close_explorer()
        if not package.loaded["snacks"] then return end
        local ok, pickers = pcall(function() return Snacks.picker.get({ source = "explorer", tab = false }) end)
        if not ok or not pickers then return end
        for _, picker in ipairs(pickers) do
          local in_picker = picker:is_focused()
          local main = picker.main
          pcall(function() picker:close() end)
          -- picker:close() defers layout:close() to vim.schedule(); close it now so :mksession
          -- and AlphaReady see the final window layout immediately.
          if picker.layout and not picker.layout.closed then
            pcall(function() picker.layout:close() end)
          end
          if in_picker and main and vim.api.nvim_win_is_valid(main) and vim.api.nvim_get_current_win() ~= main then
            pcall(vim.api.nvim_set_current_win, main)
          end
        end
      end
      _G.Explorer_Close = close_explorer

      --- Refresh the active explorer tree and visible list, if open.
      local function refresh_explorer()
        local picker = get_explorer()
        if not picker then return end
        local Tree = require("snacks.explorer.tree")
        local Actions = require("snacks.explorer.actions")
        Tree:refresh(picker:cwd())
        Actions.update(picker, { refresh = true })
      end
      _G.Explorer_Refresh = refresh_explorer

      --- Pin every window owned by the Snacks Explorer layout so `:only` never closes the sidebar.
      ---@param picker table?
      local function pin_explorer_wins(picker)
        if not picker or not picker.layout then return end
        local function pin_win(w)
          if w and w.win and vim.api.nvim_win_is_valid(w.win) then
            pcall(vim.api.nvim_set_option_value, "winpinned", true, { win = w.win })
          end
        end
        pin_win(picker.layout.root)
        for _, w in ipairs(picker.layout.box_wins or {}) do pin_win(w) end
        for _, w in pairs(picker.layout.wins or {}) do pin_win(w) end
      end

      --- Open or re-root the file explorer without toggling an already open one closed.
      ---@param opts? { cwd?: string, focus?: boolean }
      local function open_explorer(opts)
        opts = opts or {}
        local dir = opts.cwd and vim.fs.normalize(vim.fn.expand(opts.cwd)) or vim.fs.normalize(vim.fn.getcwd())
        local picker = get_explorer()
        if picker then
          if picker:cwd() ~= dir then
            picker:set_cwd(dir)
            local Tree = require("snacks.explorer.tree")
            Tree:refresh(dir)
            picker:find({ refresh = true })
          end
          if opts.focus then
            picker:focus("list")
          end
          pin_explorer_wins(picker)
        else
          local p = Snacks.explorer.open({
            cwd = dir,
            enter = opts.focus == true,
          })
          -- Show the layout immediately instead of waiting for the async finder's 10 ms progress
          -- timer, so Explorer_Get() and sidebar width fixes see the window right away.
          if p and not p.closed then
            p:show()
            pin_explorer_wins(p)
          end
        end
        if _G.Fix_Sidebar_Widths then vim.schedule(_G.Fix_Sidebar_Widths) end
      end
      _G.Explorer_Open = open_explorer

      --- Focus the file explorer, opening it first if closed.
      local function focus_explorer()
        local picker = get_explorer()
        if picker then
          picker:focus("list")
        else
          open_explorer({ cwd = _G._project_root or vim.fn.getcwd(), focus = true })
        end
      end
      _G.Explorer_Focus = focus_explorer

      --- Toggle the file explorer sidebar open or closed.
      local function toggle_explorer()
        if get_explorer() then
          close_explorer()
        else
          open_explorer({ cwd = _G._project_root or vim.fn.getcwd(), focus = true })
        end
      end
      _G.Explorer_Toggle = toggle_explorer

      --- Delete a buffer without closing windows or corrupting the sidebar layout.
      ---@param bufnr? integer Buffer number to delete (defaults to the current buffer)
      ---@param force? boolean Delete even if the buffer has unsaved changes
      local function safe_delete_buffer(bufnr, force)
        bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
        if not vim.api.nvim_buf_is_valid(bufnr) then return end

        if vim.bo[bufnr].filetype == "pdfpreview" then
          -- pdfpreview.nvim only tears down its render state on BufWipeout, which mini.bufremove's
          -- internal `:bdelete!` never fires. Reopening the same PDF would then reuse stale extmark
          -- state and error. Wipe the buffer directly instead, but first move every window off it
          -- onto another open buffer (falling back to a scratch buffer): with a sidebar open, the
          -- replacement that `:bdelete!` picks can be an empty buffer and shift focus to the
          -- explorer.
          for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
            if vim.api.nvim_win_is_valid(win) then
              -- Trust the window's alternate buffer only if it is loaded. A PDF opened through the
              -- docx auto-convert flow leaves an unlisted, unloaded ghost buffer under the old
              -- "*.docx" name (renaming a buffer never deletes the buffer for its old name, see
              -- :help :file). It can end up as the alternate, and switching to it would silently
              -- re-trigger the conversion prompt.
              local altnr = vim.api.nvim_win_call(win, function() return vim.fn.bufnr("#") end)
              if altnr > 0 and altnr ~= bufnr and vim.fn.bufloaded(altnr) == 1 then
                pcall(vim.fn.win_execute, win, "silent! keepalt buffer " .. altnr)
              end
              if vim.api.nvim_win_get_buf(win) == bufnr then
                local best, best_lastused = nil, -1
                for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
                  if info.bufnr ~= bufnr and info.loaded == 1 and info.lastused > best_lastused then
                    best, best_lastused = info.bufnr, info.lastused
                  end
                end
                if best then
                  pcall(vim.api.nvim_win_set_buf, win, best)
                else
                  local scratch = vim.api.nvim_create_buf(true, false)
                  pcall(vim.api.nvim_win_set_buf, win, scratch)
                end
              end
            end
          end
          pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        else
          -- 1. Prefer mini.bufremove for a graceful detach.
          local ok_mini, mini_bufremove = pcall(require, "mini.bufremove")
          if ok_mini and mini_bufremove.delete then
            pcall(mini_bufremove.delete, bufnr, force or false)
          else
            -- Fallback: show a clean scratch buffer in every window displaying this buffer, so the
            -- windows survive.
            for _, win in ipairs(vim.api.nvim_list_wins()) do
              if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
                local scratch = vim.api.nvim_create_buf(true, false)
                pcall(vim.api.nvim_win_set_buf, win, scratch)
              end
            end
            pcall(vim.api.nvim_buf_delete, bufnr, { force = force or false })
          end
        end

        -- 2. Check whether any normal code buffer is still visible.
        local has_code_win = false
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if is_normal_code_win(win) then
            local b = vim.api.nvim_win_get_buf(win)
            if vim.api.nvim_buf_get_name(b) ~= "" then
              has_code_win = true
              break
            end
          end
        end

        -- 3. With no code file open, close Aerial so it does not take over the screen. It loads on
        -- first use, so it only needs closing once it has been loaded.
        if not has_code_win and package.loaded["aerial"] then
          pcall(function() require("aerial").close() end)
        end

        -- 4. Refresh the explorer and restore the fixed sidebar widths.
        refresh_explorer()
        if _G.Fix_Sidebar_Widths then
          vim.schedule(_G.Fix_Sidebar_Widths)
        end
      end

      _G.Safe_Delete_Buffer = safe_delete_buffer

      --- Find a normal code window (not the explorer or Aerial), creating one if needed.
      ---@return integer winid The window ID of the code window
      local function ensure_code_window()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if is_normal_code_win(win) then
            vim.api.nvim_set_current_win(win)
            return win
          end
        end

        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(win) then
            local cfg = vim.api.nvim_win_get_config(win)
            if cfg.relative == "" then
              local buf = vim.api.nvim_win_get_buf(win)
              local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
              if ft == "alpha" then
                vim.api.nvim_set_current_win(win)
                return win
              end
            end
          end
        end

        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_is_valid(win) then
            local cfg = vim.api.nvim_win_get_config(win)
            if cfg.relative == "" then
              local buf = vim.api.nvim_win_get_buf(win)
              local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
              if ft == "snacks_layout_box" then
                -- Use `vnew` rather than `vsplit` so the new pane starts with a normal buffer and
                -- does not inherit snacks_layout_box's buffer or fixbuf autocmds.
                vim.api.nvim_win_call(win, function()
                  vim.cmd("rightbelow vnew")
                end)
                local new_win = vim.api.nvim_get_current_win()
                pcall(vim.api.nvim_set_option_value, "winfixwidth", false, { win = new_win })
                local picker = get_explorer()
                if picker then picker.main = new_win end
                if _G.Fix_Sidebar_Widths then vim.schedule(_G.Fix_Sidebar_Widths) end
                return new_win
              end
            end
          end
        end

        vim.cmd("vnew")
        return vim.api.nvim_get_current_win()
      end

      _G.Ensure_Code_Window = ensure_code_window

      --- Build the command that moves a path to the system trash. Never falls back to a permanent delete.
      ---@param target_path string Path to trash
      ---@param is_dir boolean Whether the path is a directory
      ---@return string[]? cmd Nil when no trash tool is available
      local function trash_command(target_path, is_dir)
        if is_win then
          local ps_path = target_path:gsub("/", "\\"):gsub("'", "''")
          local method = is_dir and "DeleteDirectory" or "DeleteFile"
          local script = string.format(
            "Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::%s('%s', 'OnlyErrorDialogs', 'SendToRecycleBin')",
            method, ps_path
          )
          return { "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script }
        elseif vim.fn.has("mac") == 1 then
          if vim.fn.executable("trash") == 1 then return { "trash", target_path } end
          return {
            "osascript",
            "-e", "on run argv",
            "-e", 'tell application "Finder" to delete (POSIX file (item 1 of argv))',
            "-e", "end run",
            target_path,
          }
        end
        if vim.fn.executable("gio") == 1 then return { "gio", "trash", target_path } end
        if vim.fn.executable("trash-put") == 1 then return { "trash-put", target_path } end
        if vim.fn.executable("trash") == 1 then return { "trash", target_path } end
        return nil
      end

      --- Move a file or directory to the system trash asynchronously inside a vim.async task.
      ---@async
      ---@param target_path string Path to trash
      ---@return boolean success
      local function delete_single_async(target_path)
        if not target_path or target_path == "" then return false end
        local is_dir = vim.fn.isdirectory(target_path) == 1
        local cmd = trash_command(target_path, is_dir)

        if not cmd then
          vim.notify("No trash tool found (install glib's `gio` or `trash-cli`); nothing was deleted.", vim.log.levels.ERROR, { title = "Async Delete" })
          return false
        end

        local name = vim.fn.fnamemodify(target_path, ":t")
        if name == "" then name = target_path end

        local progress = _G.Tool_Progress.start({ client = vim.fn.fnamemodify(cmd[1], ":t:r"), title = "Trashing", message = name })
        local ok, obj = vim.async.pawait(3, vim.system, cmd, {})
        vim.async.await(vim.schedule)

        if ok and obj.code == 0 then
          progress:finish({ title = "Trashed " .. name })
          -- Wipe any open buffers for the deleted path.
          for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_valid(buf) then
              local buf_name = vim.api.nvim_buf_get_name(buf)
              if buf_name ~= "" and (buf_name == target_path or (is_win and buf_name:lower() == target_path:lower())) then
                safe_delete_buffer(buf, true)
              end
            end
          end
          return true
        end

        progress:fail({ title = "Trash failed: " .. name })
        local err = ok and ((obj.stderr and obj.stderr ~= "") and obj.stderr or ("Exit code " .. tostring(obj.code))) or tostring(obj)
        vim.notify(string.format("Failed to trash '%s': %s", name, vim.trim(err)), vim.log.levels.ERROR, { title = "Async Delete" })
        return false
      end

      --- Move a file or directory to the system trash asynchronously, in the background.
      ---@param target_path string Path to trash
      ---@param on_done? fun(success: boolean) Called when the move finishes
      local function async_delete_single(target_path, on_done)
        if not target_path or target_path == "" then return end
        return vim.async.run(function()
          local success = delete_single_async(target_path)
          if on_done then on_done(success) end
          return success
        end)
      end

      --- Delete several paths asynchronously, in parallel.
      ---@param paths string[] Paths to delete
      ---@param on_done? fun(all_success: boolean) Called when every delete has finished
      local function async_delete_multiple(paths, on_done)
        if not paths or #paths == 0 then return end
        return vim.async.run(function()
          local tasks = {}
          for _, p in ipairs(paths) do
            table.insert(tasks, vim.async.run(delete_single_async, p))
          end
          local all_success = true
          local next_task = vim.async.iter(tasks)
          while true do
            local task = next_task()
            if not task then break end
            local ok, success = vim.async.pawait(task)
            if not ok or not success then all_success = false end
          end
          if vim.in_fast_event() then vim.async.await(vim.schedule) end
          if on_done then on_done(all_success) end
          return all_success
        end)
      end

      -- Expose the delete helpers globally so other sections of this config can call them.
      _G.Async_Delete_Path = async_delete_single
      _G.Async_Delete_Paths = async_delete_multiple

      -- Track loaded listed buffers so opened files keep nvim-tree's full-row background highlight.
      local open_files = {} ---@type table<string, boolean>
      local open_refresh_pending = false

      --- Rebuild the opened-files lookup table and redraw the explorer list if visible.
      local function sync_open_files()
        open_refresh_pending = false
        local next_open = {}
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted and vim.bo[buf].buftype == "" and vim.api.nvim_buf_is_loaded(buf) then
            local name = vim.api.nvim_buf_get_name(buf)
            if name ~= "" then
              next_open[vim.fs.normalize(name)] = true
            end
          end
        end
        open_files = next_open
        local picker = get_explorer()
        if picker and picker.list and picker.list.win and picker.list.win:valid() then
          picker.list.dirty = true
          pcall(function() picker.list:render() end)
        end
      end

      local function schedule_open_files_sync()
        if open_refresh_pending then return end
        open_refresh_pending = true
        vim.schedule(sync_open_files)
      end

      vim.api.nvim_create_autocmd({ "BufAdd", "BufDelete", "BufWipeout", "BufWinEnter", "BufUnload" }, {
        group = vim.api.nvim_create_augroup("SnacksExplorerOpenFiles", { clear = true }),
        callback = schedule_open_files_sync,
      })

      -- Internal copy/cut clipboard matching nvim-tree's `c` / `x` / `p` workflow.
      local clipboard = { mode = nil, paths = {} } ---@type { mode: "copy"|"cut"|nil, paths: table<string, boolean> }

      local function redraw_explorer(picker)
        if picker and picker.list and picker.list.win and picker.list.win:valid() then
          picker.list.dirty = true
          pcall(function() picker.list:render() end)
        end
      end

      local special_files = { ["Cargo.toml"] = true, ["Makefile"] = true, ["README.md"] = true, ["readme.md"] = true }
      local diag_undercurl_hl = {
        [vim.diagnostic.severity.ERROR] = "DiagnosticUnderlineError",
        [vim.diagnostic.severity.WARN] = "DiagnosticUnderlineWarn",
        [vim.diagnostic.severity.INFO] = "DiagnosticUnderlineInfo",
        [vim.diagnostic.severity.HINT] = "DiagnosticUnderlineHint",
      }
      local expand_skip_dirs = {
        [".git"] = true, ["node_modules"] = true, ["target"] = true, [".venv"] = true,
        ["build"] = true, ["dist"] = true, ["__pycache__"] = true,
        [".ccls-cache"] = true, [".zig-cache"] = true,
      }

      -- fd globs for folders the `/` search skips: every dot-folder plus the heavy ones above. The
      -- trailing slash limits them to folders, so dotfiles such as .gitignore are still found.
      local search_exclude = { ".*/", "venv/" }
      for name in pairs(expand_skip_dirs) do
        if name:sub(1, 1) ~= "." then search_exclude[#search_exclude + 1] = name .. "/" end
      end

      --- Explorer finder that skips `search_exclude` while searching. The source's own `exclude`
      --- option would also hide those folders from the normal tree view.
      ---@param opts snacks.picker.explorer.Config
      ---@type snacks.picker.finder
      local function explorer_finder(opts, ctx)
        if not ctx.filter:is_empty() then
          opts = Snacks.picker.util.shallow_copy(opts)
          opts.exclude = vim.list_extend(vim.list_extend({}, opts.exclude or {}), search_exclude)
        end
        return require("snacks.picker.source.explorer").explorer(opts, ctx)
      end

      -- Lazy-cached modules hoisted outside explorer_format so rendering every visible row avoids
      -- per-row require() and Vimscript bridge calls.
      local cached_snacks_git, cached_snacks_tree, cached_devicons

      --- Resolve the git filename highlight matching nvim-tree's palette (no right-aligned icons).
      ---@param item snacks.picker.explorer.Item
      ---@param basename string
      ---@return string?
      local function explorer_git_hl(item, basename)
        if not item.status or basename == ".git" then return nil end
        if not cached_snacks_git then cached_snacks_git = require("snacks.picker.source.git") end
        local status = cached_snacks_git.git_status(item.status)
        if status.unmerged then return "SnacksPickerGitStatusUnmerged" end
        if status.staged then return "SnacksPickerGitStatusStaged" end
        return "SnacksPickerGitStatus" .. status.status:sub(1, 1):upper() .. status.status:sub(2)
      end

      --- Format explorer rows identically to nvim-tree: root label, inline folder arrows, indent
      --- guides, nvim-web-devicons by basename, git filename colors, opened-file bg, and
      --- diagnostic undercurls without right-aligned icons. Overlay highlights are emitted as
      --- separate extmarks over the same byte range so Neovim combines fg, bg, underline, and
      --- undercurl cleanly.
      ---@param item snacks.picker.explorer.Item
      ---@param picker snacks.Picker
      ---@return snacks.picker.Highlight[]
      local function explorer_format(item, picker)
        local ret = {} ---@type snacks.picker.Highlight[]
        if not item.file then return ret end

        local byte_col = 0
        local function push(text, hl_group, field)
          local start_col = byte_col
          ret[#ret + 1] = { text, hl_group, field = field }
          byte_col = byte_col + #text
          return start_col, byte_col
        end
        local function overlay(start_col, end_col, hl_group)
          if hl_group then
            ret[#ret + 1] = { col = start_col, end_col = end_col, hl_group = hl_group }
          end
        end

        -- Root folder row (`~/.config/nvim/..` in bold blue).
        if not item.parent then
          push(vim.fn.fnamemodify(item.file, ":~:s?$?/..?"), "SnacksExplorerRoot", "file")
          return ret
        end

        -- Collect ancestors from item.parent up to depth 1, then iterate in reverse to avoid O(d^2)
        -- table.insert(..., 1, cur) shifts on every row.
        local ancestors = {}
        local cur = item.parent
        while cur and cur.parent do
          ancestors[#ancestors + 1] = cur
          cur = cur.parent
        end
        local n_anc = #ancestors
        local depth = n_anc + 1

        -- Build indent prefix matching nvim-tree (`inline_arrows = true`, no vertical edge at depth 1).
        local indent = {}
        for i = n_anc, 1, -1 do
          if i == n_anc then
            indent[#indent + 1] = "  "
          else
            indent[#indent + 1] = ancestors[i].last and "  " or "│ "
          end
        end
        if item.dir then
          indent[#indent + 1] = item.open and " " or " "
        elseif depth == 1 then
          indent[#indent + 1] = "  "
        else
          indent[#indent + 1] = item.last and "└ " or "├ "
        end
        push(table.concat(indent), "SnacksPickerTree")

        local basename = vim.fs.basename(item.file)
        if basename == "" then basename = item.file end
        local norm_path = is_win and vim.fs.normalize(item.file) or item.file
        local is_open = not item.dir and open_files[norm_path] == true
        local is_symlink = item.type == "link"

        -- Icon lookup: folder glyphs match nvim-tree; files use nvim-web-devicons by basename.
        local icon, icon_hl
        if item.dir then
          if is_symlink then
            icon = ""
          else
            if not cached_snacks_tree then cached_snacks_tree = require("snacks.explorer.tree") end
            local node = cached_snacks_tree:node(item.file)
            local is_empty = node and node.expanded and next(node.children) == nil
            if item.open then
              icon = is_empty and "" or ""
            else
              icon = is_empty and "" or ""
            end
          end
          icon_hl = "SnacksPickerDirectory"
        else
          if cached_devicons == nil then
            local ok_dev, devicons = pcall(require, "nvim-web-devicons")
            cached_devicons = ok_dev and devicons or false
          end
          if cached_devicons then
            local ext = basename:match("%.([^.]+)$")
            icon, icon_hl = cached_devicons.get_icon(basename, ext, { default = true })
          end
          icon = icon or ""
        end

        local icon_start, icon_end = push(icon, icon_hl)
        if is_open then overlay(icon_start, icon_end, "SnacksExplorerOpened") end
        push(" ")

        -- Base filename / folder highlight, then layered overlays for git, opened, diagnostics,
        -- and clipboard marks.
        local base_hl
        if item.dir then
          base_hl = "SnacksPickerDirectory"
        elseif special_files[basename] then
          base_hl = "SnacksExplorerSpecial"
        elseif is_symlink then
          base_hl = "SnacksExplorerSymlink"
        end

        local name_start, name_end = push(basename, base_hl, "file")
        overlay(name_start, name_end, explorer_git_hl(item, basename))
        if is_open then overlay(name_start, name_end, "SnacksExplorerOpened") end
        if item.severity and diag_undercurl_hl[item.severity] then
          overlay(name_start, name_end, diag_undercurl_hl[item.severity])
        end
        if clipboard.paths[norm_path] then
          overlay(name_start, name_end, clipboard.mode == "cut" and "SnacksExplorerCut" or "SnacksExplorerCopied")
        end

        if is_symlink then
          local target = vim.uv.fs_readlink(item.file)
          if target then
            push(" ➛ ", "SnacksPickerDelim")
            push(target, "SnacksExplorerSymlink")
          end
        end

        return ret
      end

      --- Open a file item in a guaranteed code window (with optional split/tab command).
      ---@param cmd? string Edit command ("split" | "vsplit" | "tab")
      local function explorer_jump_with(cmd)
        return function(picker, item, action)
          if not item or item.dir then return end
          if picker.input.filter.meta.searching then
            picker.input:set("", "")
          end
          if not is_normal_code_win(picker.main) then
            picker.main = ensure_code_window()
          end
          local act = cmd and { cmd = cmd } or action
          Snacks.picker.actions.jump(picker, item, act)
          if _G.Fix_Sidebar_Widths then vim.schedule(_G.Fix_Sidebar_Widths) end
        end
      end

      --- Confirm action: root goes up, folders toggle, files open in the last focused code pane.
      local function explorer_confirm(picker, item, action)
        if not item then return end
        local Actions = require("snacks.explorer.actions")
        local Tree = require("snacks.explorer.tree")
        if not item.parent then
          return Actions.actions.explorer_up(picker)
        end
        if item.dir then
          if picker.input.filter.meta.searching then
            return Actions.update(picker, { target = item.file })
          end
          Tree:toggle(item.file)
          return Actions.update(picker, { refresh = true })
        end
        return explorer_jump_with(nil)(picker, item, action)
      end

      --- Return focus from the explorer to the main code window without closing the sidebar.
      local function explorer_return_to_code(picker)
        if vim.api.nvim_get_mode().mode:match("^[iR]") then vim.cmd("stopinsert") end
        if is_normal_code_win(picker.main) then
          vim.api.nvim_set_current_win(picker.main)
          return
        end
        ensure_code_window()
      end

      --- Focus the window to the right of the explorer sidebar (keeps <C-l> working from the float).
      local function explorer_focus_right(picker)
        if picker.layout and picker.layout.root and picker.layout.root:valid() then
          local right_win = vim.api.nvim_win_call(picker.layout.root.win, function()
            vim.cmd("wincmd l")
            return vim.api.nvim_get_current_win()
          end)
          if right_win and right_win ~= picker.layout.root.win and vim.api.nvim_win_is_valid(right_win) then
            vim.api.nvim_set_current_win(right_win)
            return
          end
        end
        explorer_return_to_code(picker)
      end

      --- Background trash delete for selected items (or the item under the cursor), matching
      --- nvim-tree's `d` and `D` actions.
      local function explorer_async_delete(picker)
        local Actions = require("snacks.explorer.actions")
        local Tree = require("snacks.explorer.tree")
        local selected = picker:selected()
        local targets = {}

        if #selected > 0 then
          for _, item in ipairs(selected) do
            if item.file and item.parent then
              targets[#targets + 1] = item.file
            end
          end
        else
          local item = picker:current()
          if item and item.file and item.parent then
            targets[#targets + 1] = item.file
          end
        end

        if #targets == 0 then
          vim.notify("No file or folder selected for deletion", vim.log.levels.WARN, { title = "Explorer" })
          return
        end

        local prompt_msg
        if #targets == 1 then
          local name = vim.fn.fnamemodify(targets[1], ":t")
          local is_dir = vim.fn.isdirectory(targets[1]) == 1
          prompt_msg = string.format("Move %s '%s' to trash? [y/N]: ", is_dir and "folder" or "file", name)
        else
          prompt_msg = string.format("Move %d marked items to trash? [y/N]: ", #targets)
        end

        vim.ui.input({ prompt = prompt_msg }, function(choice)
          if choice and (choice:lower() == "y" or choice:lower() == "yes") then
            async_delete_multiple(targets, function()
              for _, p in ipairs(targets) do
                clipboard.paths[vim.fs.normalize(p)] = nil
                Tree:refresh(vim.fs.dirname(p))
              end
              if not picker.closed then
                if #selected > 0 then picker.list:set_selected() end
                Tree:refresh(picker:cwd())
                Actions.update(picker, { refresh = true })
              end
            end)
          end
        end)
      end

      --- Create a new file or directory using vim.ui.input (drawn at the cursor by noice).
      local function explorer_add_input(picker)
        local Actions = require("snacks.explorer.actions")
        local Tree = require("snacks.explorer.tree")
        local base_dir = picker:dir()
        vim.ui.input({ prompt = 'Create file or dir (trailing "/" for dir): ' }, function(value)
          if not value or value:match("^%s*$") then return end
          local path = vim.fs.normalize(base_dir .. "/" .. value)
          local is_file = value:sub(-1) ~= "/"
          local dir = is_file and vim.fs.dirname(path) or path
          if is_file and vim.uv.fs_stat(path) then
            vim.notify("File already exists: " .. path, vim.log.levels.WARN, { title = "Explorer" })
            return
          end
          vim.fs.mkdir(dir, { parents = true })
          if is_file then
            local f = io.open(path, "w")
            if f then f:close() end
          end
          Tree:open(dir)
          Tree:refresh(dir)
          if not picker.closed then
            Actions.update(picker, { target = path, refresh = true })
          end
        end)
      end

      --- Mark selected items (or current item) in the explorer clipboard for copy or cut.
      ---@param mode "copy"|"cut"
      local function explorer_clipboard_mark(mode)
        return function(picker)
          local items = picker:selected({ fallback = true })
          local paths = {}
          for _, item in ipairs(items) do
            if item.file and item.parent then
              paths[#paths + 1] = vim.fs.normalize(item.file)
            end
          end
          if #paths == 0 then return end
          if clipboard.mode ~= mode then
            clipboard.mode = mode
            clipboard.paths = {}
          end
          local added = 0
          for _, p in ipairs(paths) do
            if clipboard.paths[p] then
              clipboard.paths[p] = nil
            else
              clipboard.paths[p] = true
              added = added + 1
            end
          end
          if next(clipboard.paths) == nil then clipboard.mode = nil end
          if #picker:selected() > 0 then picker.list:set_selected() end
          redraw_explorer(picker)
          local label = mode == "cut" and "Cut" or "Copied"
          local count = vim.tbl_count(clipboard.paths)
          if count == 0 then
            vim.notify("Cleared explorer clipboard", vim.log.levels.INFO, { title = "Explorer" })
          elseif count == 1 and added == 1 then
            vim.notify(label .. " " .. vim.fn.fnamemodify(paths[1], ":t"), vim.log.levels.INFO, { title = "Explorer" })
          else
            vim.notify(string.format("%s %d item(s)", label, count), vim.log.levels.INFO, { title = "Explorer" })
          end
        end
      end

      --- Paste copied or cut items into the directory under the cursor.
      local function explorer_paste_clipboard(picker)
        local Actions = require("snacks.explorer.actions")
        local Tree = require("snacks.explorer.tree")
        local paths = vim.tbl_keys(clipboard.paths)
        if #paths == 0 then
          return Actions.actions.explorer_paste(picker)
        end
        local target_dir = picker:dir()
        if clipboard.mode == "cut" then
          local last_to
          for _, from in ipairs(paths) do
            local to = vim.fs.normalize(target_dir .. "/" .. vim.fn.fnamemodify(from, ":t"))
            if to ~= from then
              Snacks.rename.rename_file({ from = from, to = to })
              Tree:refresh(vim.fs.dirname(from))
              last_to = to
            end
          end
          clipboard.mode = nil
          clipboard.paths = {}
          Tree:refresh(target_dir)
          Tree:open(target_dir)
          Actions.update(picker, { target = last_to or target_dir, refresh = true })
        else
          Snacks.picker.util.copy(paths, target_dir)
          Tree:refresh(target_dir)
          Tree:open(target_dir)
          Actions.update(picker, { target = target_dir, refresh = true })
        end
      end

      --- Copy the filename, basename, relative path, or absolute path to the system clipboard.
      ---@param kind "name"|"basename"|"relative"|"absolute"
      local function explorer_yank_path(kind)
        return function(picker, item)
          if not item or not item.file then return end
          local val
          if kind == "name" then
            val = vim.fn.fnamemodify(item.file, ":t")
          elseif kind == "basename" then
            val = vim.fn.fnamemodify(item.file, ":t:r")
          elseif kind == "relative" then
            local cwd = picker:cwd()
            if item.file == cwd then
              val = "."
            elseif item.file:sub(1, #cwd + 1) == cwd .. "/" then
              val = item.file:sub(#cwd + 2)
            else
              val = vim.fn.fnamemodify(item.file, ":.")
            end
          else
            val = item.file
          end
          vim.fn.setreg("+", val)
          vim.fn.setreg('"', val)
          vim.notify("Copied: " .. val, vim.log.levels.INFO, { title = "Explorer" })
        end
      end

      --- Expand directories under the root (capped at 300, skipping heavy build/cache dirs).
      local function explorer_expand_all(picker)
        local Actions = require("snacks.explorer.actions")
        local Tree = require("snacks.explorer.tree")
        local root = Tree:find(picker:cwd())
        local expanded_count = 0
        local max_dirs = 300
        local function visit(node)
          if expanded_count >= max_dirs then return end
          if node ~= root and expand_skip_dirs[node.name] then return end
          if node.dir then
            node.open = true
            Tree:expand(node)
            expanded_count = expanded_count + 1
            for _, child in pairs(node.children) do
              if child.dir then visit(child) end
            end
          end
        end
        visit(root)
        Actions.update(picker, { refresh = true })
      end

      --- Move cursor to the parent directory node, or among siblings of the current item.
      ---@param mode "parent"|"first"|"last"|"prev"|"next"
      local function explorer_sibling_nav(mode)
        return function(picker, item)
          if not item or not item.parent then return end
          local parent_file = item.parent.file
          local target_idx
          if mode == "parent" then
            for it, idx in picker:iter() do
              if it.file == parent_file then
                target_idx = idx
                break
              end
            end
          else
            local siblings = {}
            local cur_pos
            for it, idx in picker:iter() do
              if it.parent and it.parent.file == parent_file then
                siblings[#siblings + 1] = idx
                if it.file == item.file then cur_pos = #siblings end
              end
            end
            if #siblings == 0 then return end
            if mode == "first" then
              target_idx = siblings[1]
            elseif mode == "last" then
              target_idx = siblings[#siblings]
            elseif mode == "prev" and cur_pos then
              target_idx = siblings[math.max(1, cur_pos - 1)]
            elseif mode == "next" and cur_pos then
              target_idx = siblings[math.min(#siblings, cur_pos + 1)]
            end
          end
          if target_idx then picker.list:view(target_idx) end
        end
      end

      require("snacks").setup({
        explorer = {
          enabled = true,
          replace_netrw = true,
          trash = true,
        },
        picker = {
          enabled = true,
          ui_select = false, -- Keep fzf-lua as the vim.ui.select picker.
          sources = {
            explorer = {
              finder = explorer_finder,
              hidden = true,
              ignored = true,
              follow_file = false,
              watch = true,
              diagnostics = true,
              diagnostics_open = true,
              git_status = true,
              git_status_open = true,
              git_untracked = true,
              auto_close = false,
              focus = "list",
              jump = { close = false },
              format = explorer_format,
              on_show = function(picker)
                pin_explorer_wins(picker)
              end,
              layout = {
                preset = "sidebar",
                preview = false,
                hidden = { "input" },
                auto_hide = { "input" },
                layout = {
                  position = "left",
                  width = 35,
                  min_width = 35,
                  border = "none",
                },
              },
              actions = {
                confirm = explorer_confirm,
                explorer_split = explorer_jump_with("split"),
                explorer_vsplit = explorer_jump_with("vsplit"),
                explorer_tab = explorer_jump_with("tab"),
                explorer_return = explorer_return_to_code,
                explorer_focus_right = explorer_focus_right,
                explorer_async_delete = explorer_async_delete,
                explorer_add_input = explorer_add_input,
                explorer_copy_mark = explorer_clipboard_mark("copy"),
                explorer_cut_mark = explorer_clipboard_mark("cut"),
                explorer_paste_clipboard = explorer_paste_clipboard,
                explorer_copy_name = explorer_yank_path("name"),
                explorer_copy_basename = explorer_yank_path("basename"),
                explorer_copy_relpath = explorer_yank_path("relative"),
                explorer_copy_abspath = explorer_yank_path("absolute"),
                explorer_expand_all = explorer_expand_all,
                explorer_parent = explorer_sibling_nav("parent"),
                explorer_first_sibling = explorer_sibling_nav("first"),
                explorer_last_sibling = explorer_sibling_nav("last"),
                explorer_prev_sibling = explorer_sibling_nav("prev"),
                explorer_next_sibling = explorer_sibling_nav("next"),
                explorer_toggle_mark = function(picker) picker.list:select() end,
                explorer_clear_filter = function(picker)
                  if picker.input.filter.meta.searching or picker.input:get() ~= "" then
                    picker.input:set("", "")
                    picker:find()
                  end
                end,
                explorer_escape = function(picker)
                  if picker.input.filter.meta.searching or picker.input:get() ~= "" then
                    picker.input:set("", "")
                    picker:find()
                  elseif #picker.list.selected > 0 then
                    picker.list:set_selected()
                  end
                end,
                explorer_input_cancel = function(picker)
                  if vim.api.nvim_get_mode().mode:match("^[iR]") then vim.cmd("stopinsert") end
                  if picker.input:get() ~= "" or picker.input.filter.meta.searching then
                    picker.input:set("", "")
                    picker:find()
                  end
                  picker:focus("list")
                end,
              },
              win = {
                input = {
                  b = { miniindentscope_disable = true },
                  wo = { winpinned = true },
                  keys = {
                    ["<Esc>"] = { "explorer_input_cancel", mode = { "n", "i" } },
                    ["q"] = "explorer_input_cancel",
                    ["<C-c>"] = { "explorer_input_cancel", mode = { "n", "i" } },
                    ["<M-u>"] = { "explorer_input_cancel", mode = { "n", "i" } },
                    ["<M-j>"] = { "list_down", mode = { "n", "i" } },
                    ["<M-k>"] = { "list_up", mode = { "n", "i" } },
                    ["?"] = false,
                    ["g?"] = "toggle_help_input",
                  },
                },
                list = {
                  b = { miniindentscope_disable = true },
                  wo = {
                    signcolumn = "yes:1",
                    fillchars = "eob: ",
                    winbar = "",
                    winpinned = true,
                  },
                  keys = {
                    ["q"] = { "explorer_return", desc = "Return to code" },
                    ["<Esc>"] = { "explorer_escape", desc = "Clear filter / selection" },
                    ["?"] = false,
                    ["g?"] = { "toggle_help_list", desc = "Help" },
                    ["<C-h>"] = false,
                    ["<C-j>"] = false,
                    ["<C-k>"] = false,
                    ["<C-l>"] = { "explorer_focus_right", desc = "Focus pane right" },
                    ["<M-j>"] = "list_down",
                    ["<M-k>"] = "list_up",
                    ["<CR>"] = "confirm",
                    ["o"] = "confirm",
                    ["l"] = "confirm",
                    ["<2-LeftMouse>"] = "confirm",
                    ["<BS>"] = "explorer_close",
                    ["h"] = "explorer_close",
                    ["-"] = "explorer_up",
                    ["<C-]>"] = "explorer_focus",
                    ["."] = "explorer_focus",
                    ["<C-v>"] = "explorer_vsplit",
                    ["<C-x>"] = "explorer_split",
                    ["<C-t>"] = "explorer_tab",
                    ["a"] = { "explorer_add_input", desc = "Create File Or Directory" },
                    ["r"] = "explorer_rename",
                    ["d"] = { "explorer_async_delete", nowait = true, desc = "Async Delete (Background)" },
                    ["D"] = { "explorer_async_delete", nowait = true, desc = "Async Delete (Background)" },
                    ["c"] = { "explorer_copy_mark", desc = "Copy" },
                    ["x"] = { "explorer_cut_mark", desc = "Cut" },
                    ["p"] = { "explorer_paste_clipboard", desc = "Paste" },
                    ["m"] = { "explorer_toggle_mark", desc = "Toggle Mark" },
                    ["bmv"] = { "explorer_move", desc = "Move Marked" },
                    ["y"] = { "explorer_copy_name", desc = "Copy Name" },
                    ["Y"] = { "explorer_copy_relpath", desc = "Copy Relative Path" },
                    ["gy"] = { "explorer_copy_abspath", desc = "Copy Absolute Path" },
                    ["ge"] = { "explorer_copy_basename", desc = "Copy Basename" },
                    ["s"] = { "explorer_open", desc = "Run System" },
                    ["R"] = { "explorer_update", desc = "Refresh" },
                    ["E"] = { "explorer_expand_all", desc = "Expand All" },
                    ["W"] = { "explorer_close_all", desc = "Collapse All" },
                    ["Z"] = { "explorer_close_all", desc = "Collapse All" },
                    ["H"] = "toggle_hidden",
                    ["I"] = "toggle_ignored",
                    ["f"] = { "focus_input", desc = "Live Filter: Start" },
                    ["/"] = { "focus_input", desc = "Live Filter: Start" },
                    ["F"] = { "explorer_clear_filter", desc = "Live Filter: Clear" },
                    ["P"] = { "explorer_parent", desc = "Parent Directory" },
                    ["K"] = { "explorer_first_sibling", desc = "First Sibling" },
                    ["J"] = { "explorer_last_sibling", desc = "Last Sibling" },
                    ["<"] = { "explorer_prev_sibling", desc = "Previous Sibling" },
                    [">"] = { "explorer_next_sibling", desc = "Next Sibling" },
                    -- Shadow global Shift+L/B Visual-selection keys so they never put the tree in
                    -- Visual mode.
                    ["L"] = "<Nop>",
                    ["B"] = "<Nop>",
                    ["]c"] = "explorer_git_next",
                    ["[c"] = "explorer_git_prev",
                    ["]g"] = "explorer_git_next",
                    ["[g"] = "explorer_git_prev",
                    ["]e"] = "explorer_diagnostic_next",
                    ["[e"] = "explorer_diagnostic_prev",
                    ["]d"] = "explorer_diagnostic_next",
                    ["[d"] = "explorer_diagnostic_prev",
                  },
                },
              },
            },
          },
        },
      })

      -- Hide the search input box if focus leaves it while empty (e.g. clicking back into code).
      vim.api.nvim_create_autocmd("WinLeave", {
        group = vim.api.nvim_create_augroup("SnacksExplorerHideEmptyInput", { clear = true }),
        callback = function()
          if vim.bo.filetype ~= "snacks_picker_input" then return end
          local picker = get_explorer()
          if not picker or picker.closed then return end
          vim.schedule(function()
            if picker.closed or picker:is_focused() then return end
            if picker.input:get() == "" and not picker.layout:is_hidden("input") then
              picker:toggle("input", { enable = false })
            end
          end)
        end,
      })

      sync_open_files()
    end,
  },

  -- Bufferline (transparent tab bar)
  {
    "akinsho/bufferline.nvim",
    event = "VeryLazy",
    version = "*",
    dependencies = "nvim-tree/nvim-web-devicons",
    config = function()
      require("bufferline").setup({
        options = {
          -- The tab bar is shared by all splits: closing a tab closes the file and its pane (asking
          -- about unsaved changes), and clicking a tab whose file is already open in a split jumps
          -- to that pane.
          close_command = function(bufnr) vim.schedule(function() _G.Close_File(bufnr) end) end,
          right_mouse_command = function(bufnr) vim.schedule(function() _G.Close_File(bufnr) end) end,
          left_mouse_command = function(bufnr) _G.Show_Buffer(bufnr) end,
          offsets = {
            { filetype = "snacks_layout_box", text = "File Explorer", highlight = "Directory", separator = true },
            { filetype = "aerial", text = "Code Structure", highlight = "Directory", separator = true }
          }
        },
        highlights = {
          fill = { bg = "NONE" },
          background = { bg = "NONE" },
          tab = { bg = "NONE" },
          tab_selected = { bg = "NONE" },
          tab_close = { bg = "NONE" },
          close_button = { bg = "NONE" },
          close_button_visible = { bg = "NONE" },
          close_button_selected = { bg = "NONE" },
          -- Three tiers: focused pane (bright, bold, blue bar), visible in another split (dimmer,
          -- dim bar), hidden (comment color).
          buffer_visible = { fg = "#a9b1d6", bg = "NONE" },
          buffer_selected = { fg = "#c0caf5", bg = "NONE", bold = true, italic = false },
          numbers = { bg = "NONE" },
          numbers_visible = { bg = "NONE" },
          numbers_selected = { bg = "NONE" },
          diagnostic = { bg = "NONE" },
          diagnostic_visible = { bg = "NONE" },
          diagnostic_selected = { bg = "NONE" },
          hint = { bg = "NONE" },
          hint_visible = { bg = "NONE" },
          hint_selected = { bg = "NONE" },
          info = { bg = "NONE" },
          info_visible = { bg = "NONE" },
          info_selected = { bg = "NONE" },
          warning = { bg = "NONE" },
          warning_visible = { bg = "NONE" },
          warning_selected = { bg = "NONE" },
          error = { bg = "NONE" },
          error_visible = { bg = "NONE" },
          error_selected = { bg = "NONE" },
          modified = { bg = "NONE" },
          modified_visible = { bg = "NONE" },
          modified_selected = { bg = "NONE" },
          separator = { fg = "#292e42", bg = "NONE" },
          separator_visible = { fg = "#292e42", bg = "NONE" },
          separator_selected = { fg = "#292e42", bg = "NONE" },
          indicator_selected = { fg = "#7aa2f7", bg = "NONE" },
          indicator_visible = { fg = "#3b4261", bg = "NONE" },
          pick_selected = { bg = "NONE" },
          pick_visible = { bg = "NONE" },
          pick = { bg = "NONE" },
          offset_separator = { fg = "#292e42", bg = "NONE" },
          trunc_marker = { bg = "NONE" },
        }
      })
    end
  },

  -- Treesitter parsers (nvim-treesitter). The main branch only installs parsers and queries;
  -- section 4 starts highlighting for each buffer.
  {
    "nvim-treesitter/nvim-treesitter",
    -- Loaded at startup, not at VeryLazy: its filetype table (typescriptreact to tsx, tex to latex,
    -- Markdown fence names such as ts or py) has to be registered before the first FileType, also
    -- for a file opened from the shell. It is cheap to load once install() is skipped (below).
    lazy = false,
    build = ":TSUpdate",
    config = function()
      local install_dir = vim.fn.stdpath("data") .. "/site"
      require("nvim-treesitter").setup({ install_dir = install_dir })
      -- install() takes about 4 ms even when every parser is present, so it only runs for parsers
      -- whose library or queries are missing (a first launch on a new machine), after the first
      -- screen.
      local missing = vim.tbl_filter(function(lang)
        return not (vim.uv.fs_stat(install_dir .. "/parser/" .. lang .. ".so") and vim.uv.fs_stat(install_dir .. "/queries/" .. lang))
      end, {
        "javascript", "typescript", "tsx", "jsdoc",
        "c", "cpp", "python", "html",
        "css", "lua", "markdown", "rust", "toml",
        "go", "gomod", "gowork", "gosum", "gotmpl",
        "java", "latex", "bibtex",
      })
      if #missing > 0 then
        vim.api.nvim_create_autocmd("User", {
          pattern = "VeryLazy",
          once = true,
          callback = function() require("nvim-treesitter").install(missing) end,
        })
      end
    end,
  },

  -- Formatting (conform.nvim) with formatter errors surfaced as diagnostics and quickfix items
  {
    "stevearc/conform.nvim",
    event = "VeryLazy",
    cmd = { "Format", "ConformErrors", "ConformInfo" },
    config = function()
      local conform = require("conform")
      local conform_ns = vim.api.nvim_create_namespace("conform_formatter_errors")

      --- Parse conform or formatter error output into structured items.
      ---@param err_str string Raw error string or conform log chunk
      ---@param default_bufnr? integer Current buffer number, if available
      ---@return string formatter_name
      ---@return table[] parsed_errors
      local function parse_formatter_error(err_str, default_bufnr)
        local errors = {}
        local formatter_name = "formatter"

        local fmt_match = err_str:match("Formatter '([^']+)'")
        if fmt_match then
          formatter_name = fmt_match
        end

        local default_buf_name = (default_bufnr and vim.api.nvim_buf_is_valid(default_bufnr))
            and vim.api.nvim_buf_get_name(default_bufnr) or ""

        local lines = vim.split(err_str, "\r?\n", { trimempty = true })

        for _, raw_line in ipairs(lines) do
          local line = vim.trim(raw_line)
          -- Strip the log timestamp and level prefix, e.g. "2026-08-17 08:27:03[ERROR] ".
          line = line:gsub("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d%[[%w_]+%]%s*", "")
          -- Strip the "Formatter '<name>' error:" prefix.
          local stripped_fmt, rest = line:match("^Formatter '([^']+)'%s*error:%s*(.*)")
          if stripped_fmt then
            formatter_name = stripped_fmt
            line = rest
          else
            local timeout_fmt = line:match("^Formatter '([^']+)'%s*timeout")
            if timeout_fmt then
              formatter_name = timeout_fmt
              line = "Formatter timed out"
            end
          end

          if line ~= "" then
            local parsed = nil

            -- Pattern 1: Black, "error: cannot format <file>: Cannot parse: <line>:<col>".
            local black_file, black_l, black_c = line:match("error:%s*cannot format%s+([^:]+):%s*Cannot parse.-:%s*(%d+):(%d+)")
            if black_file then
              parsed = {
                file = (black_file ~= "" and black_file ~= "-") and black_file or (default_buf_name ~= "" and default_buf_name or "<standard input>"),
                lnum = tonumber(black_l),
                col = tonumber(black_c),
                msg = "Cannot parse syntax",
              }
            end

            -- Pattern 2: Ruff, "error: Failed to parse <file>:<line>:<col>: <msg>".
            if not parsed then
              local ruff_file, ruff_l, ruff_c, ruff_msg = line:match("error:%s*Failed to parse%s+([^:]+):(%d+):(%d+):%s*(.+)")
              if ruff_file then
                parsed = {
                  file = ruff_file,
                  lnum = tonumber(ruff_l),
                  col = tonumber(ruff_c),
                  msg = ruff_msg,
                }
              end
            end

            -- Pattern 3: standard input, with or without a path prefix, e.g.
            -- "C:\...\<standard input>:11:8: expected ')', found ':='".
            if not parsed then
              local stdin_prefix, l, c, msg = line:match("^(.-)[<\\]?standard input>?:(%d+):(%d+):%s*(.+)")
              if stdin_prefix and l and c and msg then
                parsed = {
                  file = default_buf_name ~= "" and default_buf_name or (stdin_prefix ~= "" and stdin_prefix or "<standard input>"),
                  lnum = tonumber(l),
                  col = tonumber(c),
                  msg = msg,
                }
              end
            end

            -- Pattern 4: Windows drive-letter paths, e.g. "C:\path\to\file.go:11:8: msg" or
            -- "C:/path/file.py:11:8: msg".
            if not parsed then
              local drive, rest_f, l, c, msg = line:match("^([a-zA-Z]):[\\/](.-):(%d+):(%d+):%s*(.+)")
              if drive and rest_f and l and c and msg then
                parsed = {
                  file = drive .. ":\\" .. rest_f,
                  lnum = tonumber(l),
                  col = tonumber(c),
                  msg = msg,
                }
              end
            end

            -- Pattern 5: generic "<file>:<line>:<col>: <msg>".
            if not parsed then
              local f, l, c, msg = line:match("^([^:]+):(%d+):(%d+):%s*(.+)")
              if f and l and c and msg and not f:match("^[a-zA-Z]$") then
                parsed = {
                  file = f,
                  lnum = tonumber(l),
                  col = tonumber(c),
                  msg = msg,
                }
              end
            end

            -- Pattern 6: Prettier, "[error] <file>: SyntaxError: <msg> (<line>:<col>)".
            if not parsed then
              local pf, pmsg, pl, pc = line:match("%[?error%]?%s*([^:]+):%s*(.-)%s*%((%d+):(%d+)%)")
              if pf and pl and pc then
                parsed = {
                  file = pf,
                  lnum = tonumber(pl),
                  col = tonumber(pc),
                  msg = pmsg,
                }
              end
            end

            -- Pattern 7: Python traceback, 'File "<stdin>", line 10' or 'File "foo.py", line 10'.
            if not parsed then
              local py_f, py_l = line:match('File "([^"]+)", line (%d+)')
              if py_f and py_l then
                parsed = {
                  file = py_f,
                  lnum = tonumber(py_l),
                  col = 1,
                  msg = line,
                }
              end
            end

            -- Pattern 8: no column, "<file>:<line>: <msg>".
            if not parsed then
              local f, l, msg = line:match("^([^:]+):(%d+):%s*(.+)")
              if f and l and msg and not f:match("^[a-zA-Z]$") then
                parsed = {
                  file = f,
                  lnum = tonumber(l),
                  col = 1,
                  msg = msg,
                }
              end
            end

            -- Fallback: keep any line that looks like an error, warning, or timeout.
            local l_low = line:lower()
            if not parsed and (l_low:find("error") or l_low:find("fail") or l_low:find("timeout") or l_low:find("timed out") or l_low:find("syntax") or l_low:find("warn")) then
              parsed = {
                file = default_buf_name ~= "" and default_buf_name or "Conform",
                lnum = 1,
                col = 1,
                msg = line,
              }
            end

            if parsed then
              if parsed.file:find("<standard input>") or parsed.file:find("stdin") or parsed.file == "" then
                parsed.file = default_buf_name ~= "" and default_buf_name or parsed.file
              elseif default_buf_name ~= "" and (parsed.file == default_buf_name or default_buf_name:find(parsed.file, 1, true)) then
                parsed.file = default_buf_name
              end
              parsed.formatter = formatter_name
              table.insert(errors, parsed)
            end
          end
        end

        -- Drop Black's target-version safety-check warning and the generic "ParseError: bad input"
        -- line once a specific "Cannot parse" error pinpoints the real problem. They only restate
        -- it.
        local has_specific = false
        for _, e in ipairs(errors) do
          if e.msg:match("^Cannot parse") then
            has_specific = true
            break
          end
        end
        if has_specific then
          local filtered = {}
          for _, e in ipairs(errors) do
            local low = e.msg:lower()
            local is_target_version_warning = low:find("cannot parse code formatted for", 1, true) ~= nil
            local is_generic_duplicate = low == "parseerror: bad input"
            if not is_target_version_warning and not is_generic_duplicate then
              table.insert(filtered, e)
            end
          end
          errors = filtered
        end

        return formatter_name, errors
      end

      --- Clear formatter diagnostics from a buffer.
      ---@param bufnr? integer Buffer to clear (ignored if invalid)
      local function clear_conform_errors(bufnr)
        if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
          vim.diagnostic.reset(conform_ns, bufnr)
        end
      end

      --- Dispatch formatter errors to diagnostics, the quickfix list, and a notification.
      ---@param err_str string Raw formatter error output
      ---@param bufnr? integer Buffer the errors belong to
      local function handle_conform_errors(err_str, bufnr)
        if not err_str or err_str == "" then return end
        if err_str == "No formatters available for buffer" or err_str:find("No formatters available") or err_str:find("buffer was deleted") then
          return
        end
        local formatter, parsed_errors = parse_formatter_error(err_str, bufnr)

        if #parsed_errors == 0 then
          vim.notify(err_str, vim.log.levels.ERROR, { title = "Conform: " .. formatter })
          return
        end

        local qf_items = {}
        local diagnostics = {}

        for _, item in ipairs(parsed_errors) do
          if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
            local total_lines = vim.api.nvim_buf_line_count(bufnr)
            local lnum = math.min(math.max(1, item.lnum or 1), total_lines) - 1
            local col = math.max(0, (item.col or 1) - 1)
            table.insert(diagnostics, {
              bufnr = bufnr,
              lnum = lnum,
              col = col,
              severity = vim.diagnostic.severity.ERROR,
              source = "Conform (" .. formatter .. ")",
              message = item.msg,
            })
          end

          table.insert(qf_items, {
            bufnr = bufnr or 0,
            filename = (item.file ~= "" and item.file ~= "<standard input>") and item.file or (bufnr and vim.api.nvim_buf_get_name(bufnr) or "Conform"),
            lnum = item.lnum or 1,
            col = item.col or 1,
            text = string.format("[%s] %s", formatter, item.msg),
            type = "E",
          })
        end

        -- Publish the errors as diagnostics on the buffer.
        if bufnr and vim.api.nvim_buf_is_valid(bufnr) and #diagnostics > 0 then
          vim.diagnostic.set(conform_ns, bufnr, diagnostics)
        end

        -- Replace the quickfix list with the errors.
        if #qf_items > 0 then
          vim.fn.setqflist(qf_items, "r")
          vim.fn.setqflist({}, "a", { title = "Conform Formatter Errors" })
        end

        -- Show a terse notification; the full detail lives in the inline diagnostic and `:copen`.
        local notif_body
        if #parsed_errors == 1 then
          local item = parsed_errors[1]
          notif_body = string.format("%d:%d: %s", item.lnum or 1, item.col or 1, item.msg)
        else
          notif_body = string.format("%d errors — see diagnostics or :copen", #parsed_errors)
        end
        vim.notify(notif_body, vim.log.levels.ERROR, { title = "Conform: " .. formatter })
      end

      --- Format a buffer synchronously, surfacing formatter errors as diagnostics and quickfix
      --- items.
      ---@param bufnr? integer Buffer to format (defaults to the current buffer)
      ---@param opts? table Extra options merged over the default `conform.format` options
      local function format_buffer(bufnr, opts)
        bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
        opts = opts or {}
        local timeout = vim.fn.has("win32") == 1 and 3000 or 1000
        conform.format(vim.tbl_extend("force", {
          bufnr = bufnr,
          async = false,
          lsp_format = "fallback",
          timeout_ms = timeout,
          quiet = true,
        }, opts), function(err)
          if err then
            handle_conform_errors(err, bufnr)
          else
            clear_conform_errors(bufnr)
          end
        end)
      end

      -- Every formatter finds its config through lua/format_configs.lua: the nearest config of its
      -- own between the file and its project root, used exactly as written, else the personal
      -- default in formatters/. Config locations are cached per project (scanned in the
      -- background, rescanned when files are created), so a lookup is a few table reads.
      local fc = require("format_configs")
      local OXFMT_GLOBAL = fc.DEFAULTS.oxfmt

      -- A Prettier config is formatted by the project's own Prettier (node_modules/.bin/prettier, or
      -- one on PATH), so every option and plugin applies exactly. Without one, oxfmt takes the
      -- Prettier settings through `--migrate=prettier`, which writes .oxfmtrc.json into its cwd.
      -- Run it in a cache directory that links to the project's config (links keep a JS config's
      -- relative imports working), and redo it whenever the Prettier config changes. Options oxfmt
      -- can't apply are reported in a warning rather than dropped silently.
      local prettier_failures = {}
      local function oxfmt_config_from_prettier(path)
        local dir = vim.fn.stdpath("cache") .. "/oxfmt-prettier/" .. vim.fn.sha256(path):sub(1, 16)
        local out = dir .. "/.oxfmtrc.json"
        local src, cached = vim.uv.fs_stat(path), vim.uv.fs_stat(out)
        -- Redo it when oxfmt itself is updated too (its pnpm shim is rewritten), since newer
        -- releases convert Prettier settings differently (e.g. 0.73's reworked --migrate).
        local oxfmt_bin = vim.uv.fs_stat(vim.fn.exepath("oxfmt"))
        local function mtime_ns(stat) return stat and (stat.mtime.sec * 1e9 + stat.mtime.nsec) or 0 end
        local src_mtime = math.max(mtime_ns(src), mtime_ns(oxfmt_bin))
        if cached and cached.mtime.sec * 1e9 + cached.mtime.nsec >= src_mtime then return out end
        local key = path .. ":" .. src_mtime
        if prettier_failures[key] then return nil end

        vim.fs.mkdir(dir, { parents = true })
        for _, name in ipairs({ vim.fs.basename(path), ".prettierignore" }) do
          local target, link = vim.fs.dirname(path) .. "/" .. name, dir .. "/" .. name
          vim.uv.fs_unlink(link)
          if vim.uv.fs_stat(target) and not vim.uv.fs_symlink(target, link) then vim.uv.fs_copyfile(target, link) end
        end
        vim.uv.fs_unlink(out)
        local name = vim.fs.basename(path)
        local progress = _G.Tool_Progress.start({ client = "oxfmt", title = "Reading Prettier config", message = name })
        local res = vim.system({ "oxfmt", "--migrate=prettier" }, { cwd = dir, text = true }):wait(10000)
        if res.code ~= 0 or not vim.uv.fs_stat(out) then
          prettier_failures[key] = true
          progress:fail({ title = "Couldn't read " .. name })
          local detail = vim.trim((res.stderr or "") .. (res.stdout or ""))
          vim.notify(("oxfmt couldn't read %s, so the global style applies:\n%s"):format(path, detail), vim.log.levels.WARN, { title = "oxfmt" })
          return nil
        end
        progress:finish({ title = "Using " .. name })
        local skipped = {}
        for item in ("\n" .. (res.stdout or "") .. "\n" .. (res.stderr or "")):gmatch("\n%s*%- ([^\n]-not supported[^\n]*)") do table.insert(skipped, item) end
        if #skipped > 0 then
          vim.notify(("oxfmt can't apply every option in %s:\n  %s\nInstall Prettier in the project (it is then used instead) to apply them all.")
            :format(path, table.concat(skipped, "\n  ")), vim.log.levels.WARN, { title = "oxfmt" })
        end
        return out
      end

      -- A project's .editorconfig still sets indentation, line width, and line endings on top of
      -- the global style. oxfmt reads only the .editorconfig nearest its cwd, so use the merged,
      -- glob-matched properties Neovim already applied to the buffer (`b:editorconfig`) instead.
      local cached_global_oxfmt_mtime, cached_global_oxfmt_tbl = nil, nil
      local global_oxfmt_merged_cache = {} ---@type table<string, string>
      local function global_oxfmt_config(bufnr)
        local editorconfig = vim.b[bufnr].editorconfig
        if type(editorconfig) ~= "table" then return OXFMT_GLOBAL end
        local options = {}
        if editorconfig.indent_style == "tab" or editorconfig.indent_style == "space" then
          options.useTabs = editorconfig.indent_style == "tab"
        end
        options.tabWidth = tonumber(editorconfig.indent_size) or tonumber(editorconfig.tab_width)
        options.printWidth = tonumber(editorconfig.max_line_length)
        if vim.tbl_contains({ "lf", "crlf", "cr" }, editorconfig.end_of_line) then options.endOfLine = editorconfig.end_of_line end
        if vim.tbl_isempty(options) then return OXFMT_GLOBAL end

        local st = vim.uv.fs_stat(OXFMT_GLOBAL)
        local mtime = st and (st.mtime.sec .. "." .. st.mtime.nsec) or ""
        if mtime ~= cached_global_oxfmt_mtime then
          local decoded, global = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(OXFMT_GLOBAL), "\n")) end)
          cached_global_oxfmt_tbl = (decoded and type(global) == "table") and global or nil
          cached_global_oxfmt_mtime = mtime
          global_oxfmt_merged_cache = {}
        end
        if not cached_global_oxfmt_tbl then return OXFMT_GLOBAL end
        local key = ("%s:%s:%s:%s"):format(tostring(options.useTabs), tostring(options.tabWidth), tostring(options.printWidth), tostring(options.endOfLine))
        local out = global_oxfmt_merged_cache[key]
        if out and vim.uv.fs_stat(out) then return out end
        local merged = vim.json.encode(vim.tbl_extend("force", cached_global_oxfmt_tbl, options))
        out = vim.fn.stdpath("cache") .. "/oxfmt-global-" .. vim.fn.sha256(merged):sub(1, 16) .. ".json"
        if not vim.uv.fs_stat(out) then vim.fn.writefile({ merged }, out) end
        global_oxfmt_merged_cache[key] = out
        return out
      end

      --- JS/TS/CSS/HTML/JSON/YAML/Markdown: the project's own Prettier when its nearest config is a
      --- Prettier config and Prettier is installed for it, else oxfmt.
      ---@param bufnr integer
      local function js_formatter(bufnr)
        local kind, path = fc.js(vim.api.nvim_buf_get_name(bufnr))
        if kind == "prettier" and fc.prettier_bin(path) then return { "prettier" } end
        return { "oxfmt" }
      end

      -- Format on save touches only the lines changed since the last commit, as `git clang-format`
      -- does, for every formatter. Projects whose existing code doesn't match their own formatter
      -- (the Linux kernel and its .clang-format, for one) then get no unrelated churn. The
      -- formatter still runs once over the whole buffer, with the project's config, so it sees full
      -- context, and only its edits that overlap a changed line are applied; an edit spanning a
      -- changed line (a rewrapped call) applies whole. `:Format`, `<leader>cf` and `gq` format
      -- the whole file or selection as before. Files outside Git, and new files not yet in HEAD,
      -- format whole on save, since every line is new.
      --
      -- The committed text comes from `git show HEAD:<file>`, fetched in the background when a
      -- file opens and cached per file. The cache is dropped when HEAD may have moved (back from
      -- another app, leaving a terminal, a :! command, :cd), so a save after a commit diffs against
      -- the new HEAD.
      local git_base_cache = {} ---@type table<string, {lines: string[]|false}>
      local git_root_cache = {} ---@type table<string, string|false>

      ---@param file string
      ---@return boolean
      local function in_git(file)
        if file == "" or file:match("^%a[%w+.-]*://") then return false end
        local dir = vim.fs.dirname(file)
        local root = git_root_cache[dir]
        if root == nil then
          root = vim.fs.root(file, ".git") or false
          git_root_cache[dir] = root
        end
        return root ~= false
      end

      local function git_show_cmd(file) return { "git", "--no-optional-locks", "show", "HEAD:./" .. vim.fs.basename(file) } end

      ---@param file string
      ---@param res vim.SystemCompleted
      local function store_git_base(file, res)
        local lines = false
        if res.code == 0 then
          lines = vim.split(res.stdout or "", "\n", { plain = true })
          if lines[#lines] == "" then table.remove(lines) end
        end
        git_base_cache[file] = { lines = lines }
      end

      --- The file's lines at HEAD, or nil when it isn't in Git or not committed yet.
      ---@param file string
      ---@return string[]?
      local function git_base(file)
        if not in_git(file) then return nil end
        local cached = git_base_cache[file]
        if not cached then
          local ok, res = pcall(function() return vim.system(git_show_cmd(file), { cwd = vim.fs.dirname(file), text = true }):wait(3000) end)
          if not ok or not res then return nil end
          store_git_base(file, res)
          cached = git_base_cache[file]
        end
        return cached.lines or nil
      end

      ---@param file string
      local function prefetch_git_base(file)
        if git_base_cache[file] or not in_git(file) or vim.fn.isdirectory(vim.fs.dirname(file)) == 0 then return end
        pcall(vim.system, git_show_cmd(file), { cwd = vim.fs.dirname(file), text = true }, vim.schedule_wrap(function(res)
          if not git_base_cache[file] then store_git_base(file, res) end
        end))
      end

      local git_base_group = vim.api.nvim_create_augroup("ConformGitBase", { clear = true })
      vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
        group = git_base_group,
        callback = function(args)
          if vim.bo[args.buf].buftype == "" then prefetch_git_base(vim.api.nvim_buf_get_name(args.buf)) end
        end,
      })
      vim.api.nvim_create_autocmd({ "FocusGained", "TermLeave", "TermClose", "ShellCmdPost", "DirChanged" }, {
        group = git_base_group,
        callback = function(args)
          git_base_cache = {}
          if args.event == "DirChanged" then git_root_cache = {} end
          vim.schedule(function()
            if vim.bo.buftype == "" then prefetch_git_base(vim.api.nvim_buf_get_name(0)) end
          end)
        end,
      })
      -- Every loaded buffer, for when this runs after files were opened (conform loads on VeryLazy).
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then prefetch_git_base(vim.api.nvim_buf_get_name(buf)) end
      end

      local diff = vim.text and vim.text.diff or vim.diff

      --- Line ranges of `new` that differ from `old` (pure deletions leave none).
      ---@param old string[]
      ---@param new string[]
      ---@return integer[][]
      local function changed_ranges(old, new)
        local ranges = {}
        local hunks = diff(table.concat(old, "\n") .. "\n", table.concat(new, "\n") .. "\n", { result_type = "indices" }) --[[@as integer[][] ]]
        for _, h in ipairs(hunks) do
          if h[4] > 0 then table.insert(ranges, { h[3], h[3] + h[4] - 1 }) end
        end
        return ranges
      end

      --- A line's code with whitespace and quote style ignored.
      local function code_of(line) return (line:gsub("%s+", ""):gsub("'", '"')) end

      --- The diff joins neighbouring edits into one hunk, so a new line next to an old, unformatted
      --- one would drag the old line in. Split a same-size hunk into one edit per line when every
      --- line keeps its own code (only spacing or quotes change); hunks that move code between
      --- lines (rewrapping) stay whole, since applying part of them would break the code.
      ---@param old string[]
      ---@param new string[]
      ---@param hunks integer[][]
      ---@return integer[][]
      local function split_edits(old, new, hunks)
        local out = {}
        for _, h in ipairs(hunks) do
          local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
          local independent = ca == cb and ca > 1
          for k = 0, independent and ca - 1 or -1 do
            if code_of(old[sa + k]) ~= code_of(new[sb + k]) then
              independent = false
              break
            end
          end
          if independent then
            for k = 0, ca - 1 do
              if old[sa + k] ~= new[sb + k] then table.insert(out, { sa + k, 1, sb + k, 1 }) end
            end
          else
            table.insert(out, h)
          end
        end
        return out
      end

      --- CLI formatters for a save. Python and Go normally format through their attached server,
      --- which can't return its output without applying it, so their CLI formatter runs here.
      ---@param bufnr integer
      ---@return string[]
      local function save_formatters(bufnr)
        local names = {}
        for _, f in ipairs((conform.list_formatters_to_run(bufnr))) do table.insert(names, f.name) end
        if #names == 0 then
          local ft = vim.bo[bufnr].filetype
          if ft == "python" then names = { (fc.python(vim.api.nvim_buf_get_name(bufnr))) } end
          if ft == "go" then names = { "gofmt" } end
        end
        return names
      end

      --- Format only the lines changed since HEAD. Returns false when nothing could be done this way
      --- (no CLI formatter and no server that formats ranges).
      ---@param bufnr integer
      ---@param base string[]
      ---@return boolean
      local function format_changed_lines(bufnr, base)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        if vim.bo[bufnr].fileformat == "dos" then
          for i, l in ipairs(base) do base[i] = l:gsub("\r$", "") end
        end
        local ranges = changed_ranges(base, lines)
        if #ranges == 0 then
          clear_conform_errors(bufnr)
          return true
        end
        local file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t")
        local names = save_formatters(bufnr)

        if #names == 0 then
          -- Server-only filetypes: format each changed range, bottom up, where the server can.
          local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/rangeFormatting" })
          if #clients == 0 then return false end
          local progress = _G.Tool_Progress and _G.Tool_Progress.start({ client = clients[1].name, title = "Formatting changes", message = file })
          for i = #ranges, 1, -1 do
            local r = ranges[i]
            local last = vim.api.nvim_buf_get_lines(bufnr, r[2] - 1, r[2], false)[1] or ""
            pcall(vim.lsp.buf.format, { bufnr = bufnr, id = clients[1].id, async = false, timeout_ms = 1000, range = { start = { r[1], 0 }, ["end"] = { r[2], #last } } })
          end
          if progress then progress:finish({ title = "Formatted changes in " .. file }) end
          return true
        end

        local timeout = vim.fn.has("win32") == 1 and 3000 or 1000
        if vim.tbl_contains(names, "black") then timeout = math.max(timeout, 3000) end
        local progress = _G.Tool_Progress and _G.Tool_Progress.start({ client = table.concat(names, ", "), title = "Formatting changes", message = file })
        local err, formatted = conform.format_lines(names, lines, { bufnr = bufnr, timeout_ms = timeout, quiet = true })
        if err or not formatted then
          if progress then progress:fail({ title = "Format failed: " .. file }) end
          handle_conform_errors(err and err.message or "formatter returned nothing", bufnr)
          return true
        end
        clear_conform_errors(bufnr)

        -- Apply, bottom up, each formatter edit whose span in the buffer overlaps a changed line.
        local edits = split_edits(lines, formatted, diff(table.concat(lines, "\n") .. "\n", table.concat(formatted, "\n") .. "\n", { result_type = "indices", linematch = 60 }) --[[@as integer[][] ]])
        local applied = 0
        for i = #edits, 1, -1 do
          local sa, ca, sb, cb = unpack(edits[i])
          local first, last = sa, ca > 0 and (sa + ca - 1) or (sa + 1)
          for _, r in ipairs(ranges) do
            if first <= r[2] and last >= r[1] then
              local replacement = vim.list_slice(formatted, sb, sb + cb - 1)
              if ca > 0 then
                vim.api.nvim_buf_set_lines(bufnr, sa - 1, sa - 1 + ca, false, replacement)
              else
                vim.api.nvim_buf_set_lines(bufnr, sa, sa, false, replacement)
              end
              applied = applied + 1
              break
            end
          end
        end
        if progress then
          progress:finish({ title = (applied > 0 and "Formatted changes in " or "Changes already formatted in ") .. file })
        end
        return true
      end

      conform.setup({
        formatters_by_ft = {
          javascript = js_formatter,
          typescript = js_formatter,
          javascriptreact = js_formatter,
          typescriptreact = js_formatter,
          css = js_formatter,
          html = js_formatter,
          json = js_formatter,
          yaml = js_formatter,
          markdown = js_formatter,
          -- Prefer in-process LSP formatting when ruff/gopls is attached (zero fork+exec on save),
          -- falling back to the CLI formatter otherwise; [tool.black] projects still run black.
          python = function(bufnr)
            local fmt = fc.python(vim.api.nvim_buf_get_name(bufnr))
            if fmt == "ruff_format" and #vim.lsp.get_clients({ bufnr = bufnr, name = "ruff", method = "textDocument/formatting" }) > 0 then
              return {}
            end
            return { fmt }
          end,
          c = { "clang-format" },
          cpp = { "clang-format" },
          rust = { "rustfmt" },
          go = function(bufnr)
            if #vim.lsp.get_clients({ bufnr = bufnr, name = "gopls", method = "textDocument/formatting" }) > 0 then
              return {}
            end
            return { "gofmt" }
          end,
          java = { "google-java-format" },
          toml = { "taplo" },
        },
        notify_on_error = false,
        format_on_save = function(bufnr)
          local base = git_base(vim.api.nvim_buf_get_name(bufnr))
          if base and format_changed_lines(bufnr, base) then return nil end
          if base then return nil end -- in Git, but nothing can format just the changed lines
          local timeout = vim.fn.has("win32") == 1 and 3000 or 1000
          return {
            timeout_ms = timeout,
            lsp_format = "fallback",
            quiet = true,
          }, function(err)
            if err then
              handle_conform_errors(err, bufnr)
            else
              clear_conform_errors(bufnr)
            end
          end
        end,
        formatters = {
          oxfmt = {
            command = "oxfmt",
            args = function(_, ctx)
              local kind, path = fc.js(ctx.filename)
              local config = (kind == "oxfmt" and path)
                or (kind == "prettier" and oxfmt_config_from_prettier(path))
                or global_oxfmt_config(ctx.buf)
              return { "-c", config, "--stdin-filepath", "$FILENAME" }
            end,
            -- Run from where `oxfmt` would run on the CLI (the config's folder, else the project
            -- root): oxfmt reads .gitignore, .prettierignore, and .editorconfig from its working
            -- directory.
            cwd = function(_, ctx)
              local _, path, root = fc.js(ctx.filename)
              return path and vim.fs.dirname(path) or root
            end,
            stdin = true,
          },
          -- The project's own Prettier, for projects with a Prettier config (see js_formatter). It
          -- resolves the config itself from the file path, as `prettier --write` does.
          prettier = {
            inherit = false,
            command = function(_, ctx)
              local _, path = fc.js(ctx.filename)
              return path and fc.prettier_bin(path) or "prettier"
            end,
            args = { "--stdin-filepath", "$FILENAME" },
            cwd = function(_, ctx)
              local _, path, root = fc.js(ctx.filename)
              return path and vim.fs.dirname(path) or root
            end,
            stdin = true,
          },
          -- With a project config, `-style=file` lets clang-format read the nearest one itself
          -- (searching from -assume-filename's folder, in the same order, and honouring
          -- `BasedOnStyle: InheritParentConfig`). Without one, formatters/clang-format.yaml.
          ["clang-format"] = {
            prepend_args = function(_, ctx)
              if fc.find(ctx.filename, fc.NAMES["clang-format"]) then return { "-style=file" } end
              return { "-style=file:" .. fc.DEFAULTS["clang-format"] }
            end,
          },
          -- The project's rustfmt config (or formatters/rustfmt.toml), passed with --config-path and
          -- nothing overriding it: conform's --edition from Cargo.toml is left off when the config
          -- sets its own edition, and nightly-only options run on nightly rustfmt when it is
          -- installed (fc.rustfmt_toolchain warns when it isn't). It runs from the config's folder,
          -- so a rust-toolchain.toml there picks the toolchain as `cargo fmt` would.
          rustfmt = {
            args = function(self, ctx)
              local path = fc.find(ctx.filename, fc.NAMES.rustfmt)
              local args = { "--emit=stdout" }
              if not (path and fc.rustfmt_sets_edition(path)) then
                local edition = require("conform.util").parse_rust_edition(ctx.dirname) or self.options.default_edition
                table.insert(args, "--edition=" .. edition)
              end
              vim.list_extend(args, { "--config-path", path or fc.DEFAULTS.rustfmt })
              local toolchain = path and fc.rustfmt_toolchain(path)
              if toolchain then table.insert(args, 1, toolchain) end
              return args
            end,
            cwd = function(_, ctx)
              local path = fc.find(ctx.filename, fc.NAMES.rustfmt)
              return path and vim.fs.dirname(path)
            end,
          },
          -- taplo resolves a config's [[rule]] include globs from its working directory, so run it
          -- from the config's folder.
          taplo = {
            args = function(_, ctx)
              local path = fc.find(ctx.filename, fc.NAMES.taplo)
              return { "format", "--config", path or fc.DEFAULTS.taplo, "--stdin-filepath", "$FILENAME", "-" }
            end,
            cwd = function(_, ctx)
              local path = fc.find(ctx.filename, fc.NAMES.taplo)
              return path and vim.fs.dirname(path)
            end,
          },
          -- Ruff's command line (used when the ruff server isn't attached). With a project config,
          -- Ruff discovers it itself from --stdin-filename (keeping its own path resolution and
          -- `extend` chains); without one, formatters/ruff.toml. The server gets the same default
          -- through its `configuration` setting (section 3).
          ruff_format = {
            args = function(_, ctx)
              local _, config = fc.python(ctx.filename)
              local args = { "format", "--force-exclude" }
              if not config then vim.list_extend(args, { "--config", fc.DEFAULTS.ruff }) end
              return vim.list_extend(args, { "--stdin-filename", "$FILENAME", "-" })
            end,
            range_args = function(_, ctx)
              local _, config = fc.python(ctx.filename)
              local args = { "format", "--force-exclude" }
              if not config then vim.list_extend(args, { "--config", fc.DEFAULTS.ruff }) end
              local range = ("%d:%d-%d:%d"):format(ctx.range.start[1], ctx.range.start[2] + 1, ctx.range["end"][1], ctx.range["end"][2] + 1)
              return vim.list_extend(args, { "--range", range, "--stdin-filename", "$FILENAME", "-" })
            end,
            cwd = function(_, ctx)
              local _, config = fc.python(ctx.filename)
              return config and vim.fs.dirname(config)
            end,
          },
          -- Black reads the exact pyproject.toml whose [tool.black] chose it, even when a nearer
          -- pyproject.toml without one would be Black's own pick.
          black = {
            prepend_args = function(_, ctx)
              local _, config = fc.python(ctx.filename)
              return config and { "--config", config } or {}
            end,
            cwd = function(_, ctx)
              local _, config = fc.python(ctx.filename)
              return config and vim.fs.dirname(config)
            end,
          },
        },
      })

      -- Report every run (format-on-save, `:Format`, `gq`) as a bottom-right progress line that
      -- names the formatter.
      local conform_format = conform.format
      conform.format = function(opts, callback)
        opts = opts or {}
        local bufnr = (opts.bufnr and opts.bufnr ~= 0) and opts.bufnr or vim.api.nvim_get_current_buf()
        local names = {}
        local ok, formatters = pcall(conform.resolve_formatters, opts.formatters or conform.list_formatters_for_buffer(bufnr), bufnr, false, opts.stop_after_first)
        for _, formatter in ipairs(ok and formatters or {}) do table.insert(names, formatter.name) end
        -- Black takes about 0.2 s to start and 0.8 s on a 3,000-line file, close to the usual 1 s
        -- limit, so any run that includes it (on save, `:Format`, `gq`) gets 3 s.
        if vim.tbl_contains(names, "black") then
          opts = vim.tbl_extend("force", opts, { timeout_ms = math.max(opts.timeout_ms or 0, 3000) })
        end
        if #names == 0 and (opts.lsp_format or "never") ~= "never" then
          for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/formatting" })) do
            table.insert(names, client.name)
          end
        end
        if #names == 0 or not _G.Tool_Progress then return conform_format(opts, callback) end

        local file = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t")
        local progress = _G.Tool_Progress.start({ client = table.concat(names, ", "), title = "Formatting", message = file })
        local ran, result = pcall(conform_format, opts, function(err, did_edit)
          if err then
            progress:fail({ title = "Format failed: " .. file })
          else
            progress:finish({ title = (did_edit and "Formatted " or "Already formatted ") .. file })
          end
          if callback then callback(err, did_edit) end
        end)
        if not ran then
          progress:fail({ title = "Format failed: " .. file })
          error(result, 0)
        end
        return result
      end

      -- Use conform for `gq` formatting.
      vim.o.formatexpr = conform.formatexpr

      -- Interactive navigation inside the `:ConformInfo` floating window.
      vim.api.nvim_create_autocmd("FileType", {
        pattern = "conform-info",
        desc = "ConformInfo interactive error navigation & quickfix export",
        callback = function(args)
          local buf = args.buf
          -- Press `<CR>` on an error line to jump to its source file and line.
          vim.keymap.set("n", "<CR>", function()
            local line = vim.api.nvim_get_current_line()
            local _, parsed = parse_formatter_error(line, nil)
            if parsed and #parsed > 0 then
              local item = parsed[1]
              if item.file and item.file ~= "" and item.file ~= "Conform" and item.file ~= "<standard input>" then
                vim.cmd("close")
                vim.cmd("edit " .. vim.fn.fnameescape(item.file))
                pcall(vim.api.nvim_win_set_cursor, 0, { math.max(1, item.lnum or 1), math.max(0, (item.col or 1) - 1) })
              else
                vim.notify("Cannot jump: file path is stdin or not specified", vim.log.levels.WARN, { title = "ConformInfo" })
              end
            else
              vim.notify("No error line found under cursor", vim.log.levels.INFO, { title = "ConformInfo" })
            end
          end, { buf = buf, silent = true, desc = "Jump to error under cursor" })

          -- Press `E` to load every error into the quickfix list.
          vim.keymap.set("n", "E", function()
            local buf_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
            local content = table.concat(buf_lines, "\n")
            local _, parsed = parse_formatter_error(content, nil)
            if #parsed > 0 then
              local qf_list = {}
              for _, it in ipairs(parsed) do
                table.insert(qf_list, {
                  filename = (it.file ~= "" and it.file ~= "<standard input>") and it.file or "Conform",
                  lnum = it.lnum or 1,
                  col = it.col or 1,
                  text = string.format("[%s] %s", it.formatter or "formatter", it.msg),
                  type = "E",
                })
              end
              vim.fn.setqflist(qf_list, "r")
              vim.fn.setqflist({}, "a", { title = "ConformInfo Errors (" .. #qf_list .. ")" })
              vim.cmd("copen")
              vim.notify(string.format("Exported %d errors to Quickfix", #qf_list), vim.log.levels.INFO, { title = "ConformInfo" })
            else
              vim.notify("No error lines found in ConformInfo", vim.log.levels.INFO, { title = "ConformInfo" })
            end
          end, { buf = buf, silent = true, desc = "Export all errors to Quickfix" })
        end,
      })

      -- User command: format the buffer or the visual selection.
      vim.api.nvim_create_user_command("Format", function(args)
        local range = nil
        if args.count ~= -1 then
          local end_line = vim.api.nvim_buf_get_lines(0, args.line2 - 1, args.line2, true)[1]
          range = {
            start = { args.line1, 0 },
            ["end"] = { args.line2, end_line and end_line:len() or 0 },
          }
        end
        format_buffer(0, { range = range })
      end, { range = true, desc = "Format buffer or selection with Conform error handling" })

      -- User command: load recent `conform.log` errors into the quickfix list.
      vim.api.nvim_create_user_command("ConformErrors", function()
        local log = require("conform.log")
        local logfile = log.get_logfile()
        if vim.fn.filereadable(logfile) ~= 1 then
          vim.notify("No conform.log found at: " .. logfile, vim.log.levels.INFO, { title = "Conform" })
          return
        end
        local f = io.open(logfile, "r")
        if not f then
          vim.notify("Failed to open conform.log", vim.log.levels.ERROR, { title = "Conform" })
          return
        end
        local content = f:read("*a")
        f:close()

        local curr_buf = vim.api.nvim_get_current_buf()
        local _, parsed = parse_formatter_error(content, curr_buf)
        if #parsed == 0 then
          vim.notify("No errors found in conform.log", vim.log.levels.INFO, { title = "Conform" })
          return
        end

        local qf_list = {}
        for _, it in ipairs(parsed) do
          table.insert(qf_list, {
            filename = (it.file ~= "" and it.file ~= "<standard input>") and it.file or (curr_buf and vim.api.nvim_buf_get_name(curr_buf) or "Conform"),
            lnum = it.lnum or 1,
            col = it.col or 1,
            text = string.format("[%s] %s", it.formatter or "formatter", it.msg),
            type = "E",
          })
        end

        vim.fn.setqflist(qf_list, "r")
        vim.fn.setqflist({}, "a", { title = "Conform Log Errors (" .. #qf_list .. ")" })
        vim.cmd("copen")
      end, { desc = "Load errors from conform.log into Quickfix list" })

      -- Keymaps for formatting and error inspection.
      vim.keymap.set({ "n", "v" }, "<leader>cf", function() vim.cmd("Format") end, { noremap = true, silent = true, desc = "Conform: Format Buffer" })
      vim.keymap.set("n", "<leader>ce", "<cmd>ConformErrors<CR>", { noremap = true, silent = true, desc = "Conform: View Formatter Errors (Quickfix)" })
    end,
  },

  -- Completion (blink.cmp)
  {
    "saghen/blink.cmp",
    event = "VeryLazy",
    version = "*",
    dependencies = {
      "rafamadriz/friendly-snippets",
    },
    opts = {
      keymap = {
        preset = "default",
        ["<C-space>"] = { "show", "show_documentation", "hide_documentation" },
        ["<C-e>"] = { "hide", "fallback" },
        ["<CR>"] = { "accept", "fallback" },
        ["<Tab>"] = { "select_next", "snippet_forward", "fallback" },
        ["<S-Tab>"] = { "select_prev", "snippet_backward", "fallback" },
        ["<Up>"] = { "fallback" },
        ["<Down>"] = { "fallback" },
        ["<C-b>"] = { "scroll_documentation_up", "fallback" },
        ["<C-f>"] = { "scroll_documentation_down", "fallback" },
      },
      appearance = {
        use_nvim_cmp_as_default = true,
        nerd_font_variant = "mono",
      },
      fuzzy = {
        implementation = "rust",
      },
      sources = {
        default = { "lsp", "path", "snippets", "buffer" },
        providers = {
          buffer = {
            min_keyword_length = 2,
            opts = {
              get_bufnrs = function()
                return vim.iter(vim.api.nvim_list_wins())
                  :map(function(win) return vim.api.nvim_win_get_buf(win) end)
                  :filter(function(buf) return vim.bo[buf].buftype ~= "nofile" and not vim.b[buf].large_file end)
                  :totable()
              end,
            },
          },
        },
      },
      cmdline = {
        -- vim.ui.input prompts opened from the file explorer (create, rename, trash) get no
        -- completion: otherwise the buffer source shows the next word as ghost text while typing a
        -- name.
        sources = function()
          if vim.fn.getcmdtype() == "@" and _G.Is_Explorer_Ft and _G.Is_Explorer_Ft(vim.bo.filetype) then return {} end
          return { "buffer", "cmdline" }
        end,
      },
      completion = {
        list = {
          max_items = 80,
          selection = {
            preselect = false,
            auto_insert = false,
          },
        },
        menu = {
          border = "rounded",
        },
        documentation = {
          auto_show = true,
          auto_show_delay_ms = 200,
          window = {
            border = "rounded",
          },
        },
      },
      signature = {
        enabled = true,
        window = {
          border = "rounded",
        },
      },
    },
    opts_extend = { "sources.default" },
  },

  -- Diagnostics panel (trouble.nvim)
  {
    "folke/trouble.nvim",
    cmd = { "Trouble" },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      modes = { diagnostics = { auto_preview = true } },
      -- `?` opens the shortcuts sheet; move help to `g?`, as in the file explorer and Aerial.
      keys = { ["?"] = false, ["g?"] = "help" },
    },
    keys = {
      {
        "<leader>xx",
        function()
          local trouble = require("trouble")
          if trouble.is_open() then
            trouble.close()
            return
          end

          local diags = vim.diagnostic.get(0)
          if #diags == 0 then
            vim.notify("No diagnostics in active file", vim.log.levels.INFO, { title = "Diagnostics" })
            return
          end

          trouble.open({ mode = "diagnostics", focus = true })
        end,
        desc = "Diagnostics / Errors (Trouble)",
      },
    },
  },

  -- =========================================================================
  -- DEBUGGING: nvim-dap, dap-ui, and delve (Go)
  -- =========================================================================
  {
    "mfussenegger/nvim-dap",
    cmd = { "DapContinue", "DapToggleBreakpoint", "DapStepOver", "DapStepInto", "DapStepOut", "DapTerminate" },
    dependencies = {
      {
        "rcarriga/nvim-dap-ui",
        dependencies = { "nvim-neotest/nvim-nio" },
      },
      "theHamsta/nvim-dap-virtual-text",
      "leoluz/nvim-dap-go",
    },
    config = function()
      local dap = require("dap")
      local dapui = require("dapui")
      local dap_go = require("dap-go")
      local dap_vt = require("nvim-dap-virtual-text")

      -- Show variable values inline as virtual text while debugging.
      dap_vt.setup({
        commented = true,
        highlight_changed_variables = true,
        show_stop_reason = true,
      })

      -- Debugger UI layout.
      dapui.setup({
        icons = { expanded = "▾", collapsed = "▸", current_frame = "▸" },
        mappings = {
          expand = { "<CR>", "<2-LeftMouse>" },
          open = "o",
          remove = "d",
          edit = "e",
          repl = "r",
          toggle = "t",
        },
        layouts = {
          {
            elements = {
              { id = "scopes", size = 0.25 },
              { id = "breakpoints", size = 0.25 },
              { id = "stacks", size = 0.25 },
              { id = "watches", size = 0.25 },
            },
            position = "left",
            size = 40,
          },
          {
            elements = {
              { id = "repl", size = 0.5 },
              { id = "console", size = 0.5 },
            },
            position = "bottom",
            size = 10,
          },
        },
        floating = {
          border = "rounded",
          mappings = {
            close = { "q", "<Esc>" },
          },
        },
      })

      --- Locate the delve executable (`dlv`), trying ~/go/bin, then GOPATH/bin, then PATH.
      --- Handles the `.exe` suffix on Windows.
      ---@return string path Absolute path, or the bare command name if nothing was found
      local function get_delve_path()
        local is_win = vim.fn.has("win32") == 1
        local ext = is_win and ".exe" or ""

        -- 1. ~/go/bin.
        local go_bin = vim.fs.joinpath(vim.fn.expand("~/go/bin"), "dlv" .. ext)
        if vim.uv.fs_stat(go_bin) then
          return go_bin
        end

        -- 2. $GOPATH/bin, when GOPATH is set.
        if vim.env.GOPATH then
          local gopath_bin = vim.fs.joinpath(vim.env.GOPATH, "bin", "dlv" .. ext)
          if vim.uv.fs_stat(gopath_bin) then
            return gopath_bin
          end
        end

        -- 3. A `dlv` on PATH, if it is a real executable rather than a .cmd or .bat shim.
        local sys_path = vim.fn.exepath("dlv" .. ext)
        if sys_path ~= "" and not sys_path:lower():match("%.cmd$") and not sys_path:lower():match("%.bat$") then
          return sys_path
        end

        -- 4. Fall back to the bare command name.
        return is_win and "dlv.exe" or "dlv"
      end

      --- Find the Go project root: the nearest directory containing go.mod, go.work, or .git.
      ---@param bufnr? integer Buffer to start from (defaults to the current buffer)
      ---@return string root Falls back to the buffer's directory (or cwd) if no marker is found
      local function get_go_project_root(bufnr)
        local buf_name = bufnr and vim.api.nvim_buf_get_name(bufnr) or vim.api.nvim_buf_get_name(0)
        local start_dir = (buf_name ~= "") and vim.fs.dirname(buf_name) or vim.fn.getcwd()
        local root = vim.fs.root(start_dir, { "go.mod", "go.work", ".git" })
        return root or start_dir
      end

      --- Sanitize Windows path artifacts such as "./C:/..." produced by the treesitter test runner.
      ---@param prog string? Program path from a DAP configuration
      ---@return string? prog
      local function sanitize_go_program_path(prog)
        if not prog or prog == "" or prog == "${file}" or prog == "${fileDirname}" then
          return prog
        end
        prog = prog:gsub("^%./([a-zA-Z]:)", "%1"):gsub("^%.\\([a-zA-Z]:)", "%1")
        return prog
      end

      -- Set up DAP for Go (delve integration).
      dap_go.setup({
        dap_configurations = {
          {
            type = "go",
            name = "Attach remote",
            mode = "remote",
            request = "attach",
          },
        },
        delve = {
          path = get_delve_path(),
          initialize_timeout_sec = 20,
          port = "${port}",
          args = {},
          build_flags = "",
          detached = vim.fn.has("win32") == 0,
        },
      })

      -- Configure the Go adapter directly, resolving the project root and the delve binary at
      -- launch time.
      dap.adapters.go = function(callback, client_config)
        local dlv_path = get_delve_path()
        local buf_name = vim.api.nvim_buf_get_name(0)
        local start_dir = (buf_name ~= "") and vim.fs.dirname(buf_name) or vim.fn.getcwd()
        local root = (client_config and client_config.cwd) or vim.fs.root(start_dir, { "go.mod", "go.work", ".git" }) or start_dir

        if client_config then
          if not client_config.cwd then
            client_config.cwd = root
          end
          if client_config.program then
            client_config.program = sanitize_go_program_path(client_config.program)
          end
        end

        callback({
          type = "server",
          port = "${port}",
          executable = {
            command = dlv_path,
            args = { "dap", "-l", "127.0.0.1:${port}" },
            cwd = root,
            detached = vim.fn.has("win32") == 0,
          },
          options = {
            initialize_timeout_sec = 20,
          },
        })
      end

      -- Open the UI when a debug session starts. It stays open after execution terminates, so
      -- variables and stack traces can still be inspected.
      dap.listeners.after.event_initialized["dapui_config"] = function()
        dapui.open()
      end

      -- Custom signs for breakpoints and the execution pointer.
      vim.fn.sign_define("DapBreakpoint", { text = "🔴", texthl = "DapBreakpoint", linehl = "", numhl = "" })
      vim.fn.sign_define("DapBreakpointCondition", { text = "🟡", texthl = "DapBreakpointCondition", linehl = "", numhl = "" })
      vim.fn.sign_define("DapBreakpointRejected", { text = "🔘", texthl = "DapBreakpointRejected", linehl = "", numhl = "" })
      vim.fn.sign_define("DapLogPoint", { text = "📝", texthl = "DapLogPoint", linehl = "", numhl = "" })
      vim.fn.sign_define("DapStopped", { text = "▶️", texthl = "DapStopped", linehl = "DapStoppedLine", numhl = "" })
      vim.api.nvim_set_hl(0, "DapStoppedLine", { default = true, link = "Visual" })
    end,
  },

  -- Jupyter: inline cell execution and output (molten-nvim). It loads on its commands and keys
  -- only: a python filetype trigger loaded it alongside the first Python buffer of every session,
  -- although the remote plugin does nothing until a kernel is started. Inline plots go through
  -- lua/load_image_nvim.lua on top of Neovim 0.13's `vim.ui.img`.
  {
    "benlubas/molten-nvim",
    version = "^1.0.0",
    cmd = { "MoltenInit", "MoltenEvaluateCell", "MoltenReevaluateCell", "MoltenDelete", "MoltenShowOutput" },
    build = ":UpdateRemotePlugins",
    init = function()
      vim.g.molten_image_provider = "image.nvim"
      vim.g.molten_output_virt_lines = true
      vim.g.molten_wrap_output = true
      vim.g.molten_virt_text_output = true
      vim.g.molten_auto_open_output = false
      vim.g.molten_cover_empty_lines = true
    end,
    keys = {
      { "<leader>mi", "<cmd>MoltenInit<CR>", desc = "Initialize Jupyter Kernel" },
      { "<leader>rc", "<cmd>MoltenEvaluateCell<CR>", desc = "Evaluate Cell Inline" },
      { "<leader>rd", "<cmd>MoltenDelete<CR>", desc = "Delete Cell Output" },
      { "<leader>ro", "<cmd>MoltenShowOutput<CR>", desc = "Show Output Float Window" },
      { "<leader>rr", "<cmd>MoltenReevaluateCell<CR>", desc = "Re-evaluate Cell" },
      { "<leader>r", ":<C-u>MoltenEvaluateVisual<CR>", mode = "v", desc = "Evaluate Visual Selection Inline" },
    },
  },

  { "nvim-mini/mini.bufremove", version = "*", event = "VeryLazy", config = function() require("mini.bufremove").setup() end },
  {
    "mechatroner/rainbow_csv",
    ft = { "csv", "tsv" },
    cmd = { "RainbowDelim", "RainbowDelimSimple", "RainbowDelimQuoted", "NoRainbowDelim" },
    init = function()
      -- Stop the "Col N, name" hint from being echoed on every cursor move
      vim.g.disable_rainbow_hover = 1
    end,
  },
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    config = function()
      local tokyonight_theme = require("lualine.themes.tokyonight")
      for _, mode in pairs(tokyonight_theme) do
        if type(mode) == "table" and mode.c then
          mode.c.bg = "NONE"
        end
      end
      if tokyonight_theme.inactive then
        if tokyonight_theme.inactive.a then tokyonight_theme.inactive.a.bg = "NONE" end
        if tokyonight_theme.inactive.b then tokyonight_theme.inactive.b.bg = "NONE" end
        if tokyonight_theme.inactive.c then tokyonight_theme.inactive.c.bg = "NONE" end
      end

      -- Branch and diff counts come from gitsigns, which already tracks them, instead of lualine
      -- watching .git/HEAD and running its own `git diff` for every buffer.
      local function gitsigns_diff()
        local status = vim.b.gitsigns_status_dict
        if status then
          return { added = status.added, modified = status.changed, removed = status.removed }
        end
      end

      require("lualine").setup({
        options = {
          theme = tokyonight_theme,
          component_separators = { left = '', right = '' },
          section_separators = { left = '', right = '' },
          -- No timers: by default lualine re-renders every 1000 ms and polls its refresh queue
          -- every 16 ms, even when idle. A 0 interval makes the render timers fire once at setup
          -- and stop. The poller can't be 0 (lualine resets anything <= 0 to 16 ms), so it
          -- repeats every 2^31 - 1 ms (24.8 days): it runs once at setup and then stays idle. The
          -- statusline is redrawn only by the events below; lualine's own event list is cut to
          -- one event, since its handlers only queue a refresh for that poller.
          refresh = { statusline = 0, tabline = 0, winbar = 0, refresh_time = 2 ^ 31 - 1, events = { "VimResized" } },
        },
        sections = {
          lualine_b = { { "b:gitsigns_head", icon = "" }, { "diff", source = gitsigns_diff }, "diagnostics" },
          -- Native C statusline format strings match lualine's default progress/location output
          -- without needing CursorMoved / CursorMovedI Lua refreshes on every keypress/motion.
          lualine_y = { "%P" },
          lualine_z = { "%3l:%-2c" },
        },
      })

      -- Redraw the statusline when something it shows can change: mode, buffer and window
      -- switches, edits and saves, filetype and format, diagnostics, and gitsigns' branch and hunk
      -- updates. Cursor position/progress are updated natively in C via %3l:%-2c and %P. Bursts in
      -- one event-loop tick (e.g. BufEnter + WinEnter) collapse into one redraw.
      local pending = false
      local function refresh_statusline()
        if pending then return end
        pending = true
        vim.schedule(function()
          pending = false
          pcall(require("lualine").refresh, { scope = "tabpage", place = { "statusline" }, trigger = "autocmd", force = true })
        end)
      end
      local group = vim.api.nvim_create_augroup("LualineEventRefresh", { clear = true })
      vim.api.nvim_create_autocmd({
        "ModeChanged", "BufEnter", "WinEnter", "WinClosed",
        "BufWritePost", "FileType", "DiagnosticChanged", "DirChanged",
        "FocusGained", "VimResized", "SessionLoadPost", "FileChangedShellPost",
      }, { group = group, callback = refresh_statusline })
      vim.api.nvim_create_autocmd("OptionSet", {
        group = group, pattern = { "modified", "fileformat", "fileencoding", "readonly" }, callback = refresh_statusline,
      })
      vim.api.nvim_create_autocmd("User", { group = group, pattern = "GitSignsUpdate", callback = refresh_statusline })
    end,
  },
  { "nvim-mini/mini.pairs", version = "*", event = "VeryLazy", config = function() require("mini.pairs").setup() end },
  { "folke/which-key.nvim", event = "VeryLazy", config = function() require("which-key").setup({ delay = 500, win = { border = "rounded" } }) end },
  { "lewis6991/gitsigns.nvim", event = "VeryLazy", config = function() require("gitsigns").setup({ current_line_blame = false, max_file_length = 20000, update_debounce = 200, current_line_blame_opts = { delay = 500, virt_text_pos = 'eol' } }) end,
    keys = { { "<leader>gb", "<cmd>Gitsigns toggle_current_line_blame<CR>", desc = "Toggle Line Blame" } },
  },

  -- Markdown rendering in the buffer (render-markdown.nvim)
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown" },
    dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-tree/nvim-web-devicons" },
    opts = {
      heading = {
        enabled = true,
        icons = { "󰲡 ", "󰲣 ", "󰲥 ", "󰲧 ", "󰲩 ", "󰲫 " },
      },
      checkbox = { enabled = true },
      bullet = { enabled = true },
      -- Scratch buffers (the `?` shortcuts sheet, hover windows) are only read, so the cursor line
      -- stays rendered too instead of switching to its Markdown source.
      overrides = {
        buftype = {
          nofile = {
            anti_conceal = { enabled = false },
            win_options = { concealcursor = { rendered = "nvc" } },
          },
        },
      },
    },
    keys = {
      { "<leader>mp", "<cmd>RenderMarkdown toggle<CR>", ft = "markdown", desc = "Toggle Markdown Render" },
    },
  },

  -- =========================================================================
  -- UI: APPEARANCE AND MOTION
  -- =========================================================================

  -- Animated cursor trail (toggle: <leader>uc). Every frame makes Neovim redraw the screen (about
  -- 1.5 ms of CPU), so the trail renders at the plugin's default 60 FPS (time_interval = 17 ms):
  -- 120 FPS drew twice the frames, and at 240 FPS holding j kept about half a CPU core busy. The
  -- plugin moves the trail by real elapsed time, so its length and speed are the same at any rate;
  -- only the number of frames changes. The default delays (delay_after_key = 5 ms,
  -- delay_event_to_smear = 1 ms) also stay: at 0, a keypress and the cursor event it causes each
  -- started an update, redrawing twice for one move.
  {
    "sphamba/smear-cursor.nvim",
    event = "VeryLazy",
    keys = { { "<leader>uc", "<cmd>SmearCursorToggle<CR>", desc = "Toggle Cursor Smear" } },
    opts = {
      -- A quick glide with a short tail. Simulated with the plugin's own physics (60 FPS), the
      -- head lands in 51-85 ms, the whole smear clears in 85-170 ms (5-10 frames, from `j` to
      -- `G`), and the tail stays within 8 cells. The previous soft values (0.2 / 0.12 / 0.65)
      -- lingered for 0.4-1 s.
      cursor_color = "#7aa2f7",
      stiffness = 0.75, -- Head snaps toward the target.
      trailing_stiffness = 0.5, -- Tail follows closely, so the trail stays short.
      damping = 0.9, -- Settles without bouncing past the target.
      trailing_exponent = 3,
      anticipation = 0.1,
      distance_stop_animating = 0.1,
      max_length = 8, -- Cap the tail on long jumps such as G or gg (plugin default 25).
      color_levels = 32,
      legacy_computing_symbols_support = true,
      legacy_computing_symbols_support_vertical_bars = true,
      use_diagonal_blocks = true,
      smear_between_neighbor_lines = true,
      smear_between_buffers = true,
      scroll_buffer_space = true,
      -- Skip only dashboard and terminal/TUI buffers where cursor smearing is unwanted; keep
      -- sidebars (Snacks explorer, Aerial, Trouble) animated normally.
      filetypes_disabled = { "alpha", "fzf", "terminals" },
    },
  },


  -- Indent guides with an animated current-scope line
  {
    "nvim-mini/mini.indentscope",
    version = "*",
    event = "VeryLazy",
    opts = {
      symbol = "│",
      options = { try_as_border = true },
      draw = { delay = 50 },
    },
    config = function(_, opts)
      local indentscope = require("mini.indentscope")
      -- The line grows one row per step (n steps), easing out (quadratic: step s waits in
      -- proportion to s). The sweep takes 12ms per step, clamped to 120-220ms: long scopes get a
      -- visible glide, short ones finish before their few rows look like discrete jumps.
      opts.draw.animation = function(s, n)
        local total = math.min(220, math.max(120, 12 * n))
        return total * s / (n * (n + 1) / 2)
      end
      indentscope.setup(opts)

      vim.api.nvim_create_autocmd("FileType", {
        pattern = {
          "alpha",
          "dashboard",
          "fzf",
          "help",
          "lazy",
          "mason",
          "neo-tree",
          "snacks_layout_box",
          "snacks_picker_list",
          "snacks_picker_input",
          "snacks_picker_preview",
          "notify",
          "terminals",
          "trouble",
          "checkhealth",
          "aerial",
          "dapui_scopes",
          "dapui_breakpoints",
          "dapui_stacks",
          "dapui_watches",
          "dapui_console",
          "dap-repl",
        },
        callback = function()
          vim.b.miniindentscope_disable = true
        end,
      })
    end,
  },

  -- Breadcrumb winbar
  {
    "Bekaboo/dropbar.nvim",
    event = "VeryLazy",
    opts = {
      bar = {
        update_debounce = 80,
      },
    },
  },

  -- Floating cmdline, notifications, and messages
  {
    "folke/noice.nvim",
    event = "VeryLazy",
    dependencies = { "MunifTanjim/nui.nvim", "rcarriga/nvim-notify" },
    opts = {
      lsp = {
        -- blink.cmp owns signature help; disabling noice's prevents duplicate
        -- textDocument/signatureHelp RPCs and competing popups on `(` / `,`.
        signature = { enabled = false },
        override = {
          ["vim.lsp.util.convert_input_to_markdown_lines"] = true,
        },
      },
      presets = {
        bottom_search = true,
        command_palette = true,
        long_message_to_split = true,
        lsp_doc_border = true,
      },
      views = {
        -- vim.ui.input prompts (LSP rename, file and trash prompts) open in a box just below the
        -- cursor line, or above it when there is no room below, so the text being renamed stays
        -- visible. Neovim's vim.ui.input calls input(), which noice draws with this view; `:`
        -- commands keep the command palette at the top. (Row 1 would put the top border on the
        -- cursor line.)
        cmdline_input = {
          relative = "cursor",
          anchor = "auto",
          position = { row = 2, col = 0 },
          size = { min_width = 40, width = "auto", height = "auto" },
        },
      },
    },
  },

  -- Inline color swatches for color codes
  {
    "brenoprata10/nvim-highlight-colors",
    event = "VeryLazy",
    opts = {
      render = "background",
      enable_named_colors = true,
      exclude_buftypes = { "nofile", "prompt", "quickfix", "help" },
      exclude_filetypes = {
        "alpha", "aerial", "trouble", "notify", "lazy", "pdfpreview", "image_nvim",
        "snacks_layout_box", "snacks_picker_list", "snacks_picker_input", "snacks_picker_preview",
        "dap-repl", "dapui_scopes", "dapui_breakpoints", "dapui_stacks", "dapui_watches", "dapui_console",
      },
      exclude_buffer = function(bufnr)
        return vim.b[bufnr].large_file == true
      end,
    },
  },

  -- Scrollbar showing diagnostics and git changes (toggle: <leader>us)
  -- v2, from main (merged there on 2026-11-18). To go back to v1, set `branch = "v1"` and
  -- restore the v1 options.
  {
    "petertriho/nvim-scrollbar",
    event = "VeryLazy",
    keys = { { "<leader>us", "<cmd>ScrollbarToggle<CR>", desc = "Toggle Scrollbar" } },
    opts = {
      -- Cursor and diagnostic marks are on by default. Search matches and native marks are new in
      -- v2 and stay off, as in v1.
      providers = { gitsigns = true, search = false, marks = false },
      scrollbar = { throttle_ms = 33 },
      exclude = {
        buftypes = { prompt = true, quickfix = true },
        filetypes = {
          alpha = true, aerial = true, trouble = true, notify = true, lazy = true,
          pdfpreview = true, image_nvim = true,
          snacks_layout_box = true, snacks_picker_preview = true,
          ["dap-repl"] = true, dapui_scopes = true, dapui_breakpoints = true,
          dapui_stacks = true, dapui_watches = true, dapui_console = true,
        },
        -- The shortcuts sheet's tables fill the window; the bar would cover their right edge.
        when = function(ctx)
          return vim.b[ctx.bufnr].large_file == true or vim.b[ctx.bufnr].shortcuts_sheet == true
        end,
      },
    },
  },

  -- PDF preview: renders pages as images in the buffer via the Kitty graphics protocol.
  -- Keys: j/k scroll pages, h/l pan, +/- zoom, 0 fit width, {n}G jump to page, q close.
  -- Lazy-loaded on first PDF open or Pdf* command so sessions without PDFs pay zero startup time
  -- and zero global autocmd overhead.
  {
    "SUZ-tsinghua/pdfpreview.nvim",
    main = "pdfpreview",
    cmd = { "PdfOpen", "PdfZoom", "PdfPage", "PdfClose", "PdfCopy", "PdfTranslate", "PdfReload", "PdfStats" },
    build = vim.fn.has("mac") == 1 and "make native" or nil,
    opts = { auto_open = true },
    init = function()
      vim.api.nvim_create_autocmd("BufReadCmd", {
        group = vim.api.nvim_create_augroup("PdfPreviewLazy", { clear = true }),
        pattern = { "*.pdf", "*.PDF" },
        once = true,
        callback = function(ev)
          require("lazy").load({ plugins = { "pdfpreview.nvim" } })
          require("pdfpreview").open(ev.file, ev.buf)
        end,
      })
    end,
  },

}, {
  -- The update checker is started below, 10 s after launch, rather than by lazy.nvim itself.
  checker = { enabled = false, notify = false, frequency = 86400 },
  change_detection = { enabled = false, notify = false },
  performance = {
    rtp = {
      disabled_plugins = {
        "gzip", "matchit", "matchparen", "netrwPlugin", "tarPlugin", "tohtml", "tutor", "zipPlugin",
      },
    },
  },
  rocks = { enabled = false }
})

-- Start lazy.nvim's daily update schedule 10 s after launch without running `Manage.log` (which
-- otherwise forks 37 parallel `git log` processes on every session open >10 s just to preload
-- commit logs). `fast_check()` inspects local refs in pure Lua and `schedule()` keeps the daily
-- background check, its progress line, and `:Lazy`'s update status working as before.
vim.api.nvim_create_autocmd("User", {
  pattern = "VeryLazy",
  once = true,
  callback = function()
    vim.defer_fn(function()
      local checker = require("lazy.manage.checker")
      checker.fast_check()
      checker.schedule()
    end, 10000)
  end,
})

-- =========================================================================
-- 3. LSP SERVERS (native vim.lsp.config / vim.lsp.enable)
-- =========================================================================

-- Completion capabilities are registered by blink.cmp itself (plugin/blink-cmp.lua) when it loads.

-- Stop synchronous disk appends to ~/.local/state/nvim/lsp.log during normal editing (raise to
-- ERROR or DEBUG temporarily when troubleshooting a server).
vim.lsp.log.set_level(vim.log.levels.OFF)

-- nvim-highlight-colors handles both regex and LSP document colors; turn off Neovim 0.13's
-- built-in document_color provider so textDocument/documentColor isn't requested twice.
if vim.lsp.document_color then
  vim.lsp.document_color.enable(false)
end

-- TypeScript / JavaScript: TypeScript 7's native language server (`tsc --lsp`). pnpm's `tsc` is
-- a Node script that execs the native binary, so `upall` links that binary as ~/.local/bin/tsgo
-- and the server starts without Node (plain `tsc` is the fallback). As of 7.1.2 (December 2026)
-- the server has no refactor code actions (extract, move to file, convert export, infer return
-- type).
vim.lsp.config("tsgo", {
  cmd = { vim.fn.executable("tsgo") == 1 and "tsgo" or "tsc", "--lsp", "--stdio" },
  -- Bound the Go runtime's heap spikes and keep goroutines on fast P-cores on this hybrid CPU.
  cmd_env = { GOMEMLIMIT = "2GiB", GOMAXPROCS = "8" },
  filetypes = {
    "javascript",
    "javascriptreact",
    "javascript.jsx",
    "typescript",
    "typescriptreact",
    "typescript.tsx",
  },
  root_markers = { "tsconfig.json", "package.json", "jsconfig.json", ".git" },
  on_init = function(client)
    -- oxfmt owns all JS/TS formatting; strip tsgo's formatting capabilities so fallback/on-type
    -- formatting hooks never trigger.
    local caps = client.server_capabilities
    if caps then
      caps.documentFormattingProvider = nil
      caps.documentRangeFormattingProvider = nil
      caps.documentOnTypeFormattingProvider = nil
    end
  end,
  settings = {
    typescript = {
      format = { enabled = false },
      disableAutomaticTypeAcquisition = true,
      workspaceSymbols = { excludeLibrarySymbols = true },
      updateImportsOnFileMove = { enabled = "always" },
      preferences = {
        autoImportFileExcludePatterns = { "**/node_modules/.cache/**", "**/dist/**", "**/build/**", "**/.next/**" },
      },
      suggest = {
        completeFunctionCalls = true,
      },
      inlayHints = {
        parameterNames = { enabled = "literals" },
        parameterTypes = { enabled = true },
        variableTypes = { enabled = false },
        propertyDeclarationTypes = { enabled = true },
        functionLikeReturnTypes = { enabled = true },
        enumMemberValues = { enabled = true },
      },
    },
    javascript = {
      format = { enabled = false },
      disableAutomaticTypeAcquisition = true,
      workspaceSymbols = { excludeLibrarySymbols = true },
      updateImportsOnFileMove = { enabled = "always" },
      preferences = {
        autoImportFileExcludePatterns = { "**/node_modules/.cache/**", "**/dist/**", "**/build/**", "**/.next/**" },
      },
      suggest = {
        completeFunctionCalls = true,
      },
      inlayHints = {
        parameterNames = { enabled = "literals" },
        parameterTypes = { enabled = true },
        variableTypes = { enabled = false },
        propertyDeclarationTypes = { enabled = true },
        functionLikeReturnTypes = { enabled = true },
        enumMemberValues = { enabled = true },
      },
    },
  },
})

-- Oxlint (linting): cap Rayon worker threads so single-file linting doesn't spawn 22 threads or
-- contend with tsgo on P-cores.
vim.lsp.config("oxlint", {
  cmd = { "oxlint", "--lsp", "--threads=4" },
  cmd_env = { RAYON_NUM_THREADS = "4" },
  filetypes = {
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "vue",
    "svelte",
    "astro",
  },
  root_markers = {
    ".oxlintrc.json",
    ".oxlintrc.jsonc",
    "oxlint.config.ts",
    "package.json",
    ".git",
  },
})

vim.lsp.config("clangd", {
  -- Background indexing runs at the lowest thread priority, so it never competes with editing,
  -- and preambles (PCHs) stay in memory instead of being written to and read back from disk.
  cmd = { "clangd", "--background-index-priority=background", "--pch-storage=memory" },
  filetypes = { "c", "cpp", "objc", "objcpp" },
  root_markers = { "compile_commands.json", "compile_flags.txt", ".clangd", ".git" },
})
-- Python: ty (Astral's type checker and language server, a native binary installed with
-- `uv tool install ty` and updated by `upall`) gives completion, hover, navigation and renames in
-- every Python file, and finds the project's .venv by itself. Type errors are ty's and lint is
-- Ruff's, unless the project configures other type checkers (mypy, pyright, basedpyright,
-- pyrefly, zuban) or linters (flake8, pylint). lua/python_tools.lua picks them per project and
-- runs them from the project's .venv; `:PythonTools` shows what a buffer uses. The servers below
-- only start where it picks them, and ty's type errors are switched off where another checker
-- takes over. That is decided when a server starts, so `:lsp restart` after changing a project's
-- tools.
local python_tools = require("python_tools")

vim.lsp.config("ty", {
  cmd = { "ty", "server" },
  -- Keep Rayon/Salsa workers on fast P-cores instead of spawning 22 threads per instance.
  cmd_env = { TY_MAX_PARALLELISM = "6", RAYON_NUM_THREADS = "6" },
  filetypes = { "python" },
  root_markers = { "ty.toml", "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile", ".venv", ".git" },
  settings = {
    ty = {
      diagnosticMode = "openFilesOnly",
      -- No suggestions for names not yet imported, as before.
      completions = { autoImport = false },
    },
  },
  before_init = function(_, config)
    if not python_tools.ty_checks(config.root_dir) then config.settings.ty.diagnosticMode = "off" end
  end,
})

-- Diagnostics-only Python servers: `diagnostics_only` removes their completion, hover and
-- navigation, so those come once, from ty. Their code actions stay (Ruff's fixes, ignore comments),
-- and Ruff keeps document formatting so conform.nvim formats Python in-process without fork+exec.
vim.lsp.config("ruff", {
  cmd = python_tools.cmd("ruff", { "server" }, { RAYON_NUM_THREADS = "4" }),
  filetypes = { "python" },
  root_dir = python_tools.root_dir("ruff"),
  -- A project's own Ruff config always wins (filesystemFirst); files without one format with the
  -- personal default in formatters/ruff.toml, the same file conform's ruff_format falls back to.
  init_options = {
    settings = {
      configuration = vim.fn.stdpath("config") .. "/formatters/ruff.toml",
      configurationPreference = "filesystemFirst",
    },
  },
  on_init = python_tools.diagnostics_only,
})
for _, name in ipairs({ "pyright", "basedpyright" }) do
  vim.lsp.config(name, {
    cmd = python_tools.cmd(name, { "--stdio" }),
    filetypes = { "python" },
    root_dir = python_tools.root_dir(name),
    -- Not `disableLanguageServices`: pyright then answers diagnostic pulls with nothing.
    settings = { [name] = { disableOrganizeImports = true } },
    -- Push diagnostics. With pull, the errors of a file opened as Neovim starts (`nvim m.py`)
    -- often never arrived: 5 of 6 test runs, against 6 of 6 in about 1.2 s pushed.
    before_init = function(params) params.capabilities.textDocument.diagnostic = nil end,
    on_init = python_tools.diagnostics_only,
  })
end
vim.lsp.config("pyrefly", {
  cmd = python_tools.cmd("pyrefly", { "lsp" }),
  filetypes = { "python" },
  root_dir = python_tools.root_dir("pyrefly"),
  settings = { python = { pyrefly = { disableLanguageServices = true } } },
  on_init = python_tools.diagnostics_only,
})
vim.lsp.config("zuban", {
  cmd = python_tools.cmd("zuban", { "server" }),
  filetypes = { "python" },
  root_dir = python_tools.root_dir("zuban"),
  on_init = python_tools.diagnostics_only,
})
-- mypy, flake8 and pylint have no language server: check on open and after each save.
python_tools.setup()
-- Rust (rust-analyzer). `cargo.features = "all"` replaces the legacy `cargo.allFeatures` key.
-- `cargo.targetDir = true` gives its check runs their own target directory (target/rust-analyzer),
-- so they no longer wait on, or invalidate, the Cargo build lock of `cargo build` / `cargo run`.
-- `check.workspace = true` is rust-analyzer's default, spelled out: saving library code checks the
-- whole workspace, so the crates that use the saved one get their errors too.
--
-- One server per Cargo workspace. A server loads the whole workspace (2+ GB on a large one), and
-- Neovim reuses a server only for the exact same root, so the root is the workspace root from
-- `cargo locate-project --workspace` rather than the nearest Cargo.toml. The member crates of a
-- workspace then share one server and one cargo check. A file outside any Cargo workspace falls
-- back to the nearest Cargo.toml, rust-project.json or .git, as before. Dependency and std sources
-- (go-to-definition into ~/.cargo/registry, ~/.cargo/git or the rustup toolchains) join the
-- server of the Rust buffer entered last instead of starting one of their own.
local rust_library_dirs = vim.tbl_map(vim.fs.normalize, {
  (vim.env.CARGO_HOME or "~/.cargo") .. "/registry/src",
  (vim.env.CARGO_HOME or "~/.cargo") .. "/git/checkouts",
  (vim.env.RUSTUP_HOME or "~/.rustup") .. "/toolchains",
})
local rust_last_root ---@type string? root of the server of the Rust buffer entered last

local function is_rust_library(bufnr)
  local file = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
  return vim.iter(rust_library_dirs):any(function(dir) return vim.fs.relpath(dir, file) ~= nil end)
end

local rust_root_cache = {} ---@type table<string, string|false>
vim.api.nvim_create_autocmd("BufWritePost", {
  group = vim.api.nvim_create_augroup("rust_root_cache_clear", { clear = true }),
  pattern = { "Cargo.toml", "rust-project.json" },
  callback = function() rust_root_cache = {} end,
})

local function rust_root_dir(bufnr, on_dir)
  local file = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
  local fallback = vim.fs.root(bufnr, { "Cargo.toml", "rust-project.json", ".git" })
  -- Dependency and std sources reuse an existing workspace client via rust_reuse_client().
  if is_rust_library(bufnr) then return on_dir(fallback) end
  local dir = vim.fs.dirname(file)
  local cached = rust_root_cache[dir]
  if cached ~= nil then return on_dir(cached or fallback) end
  if not vim.uv.fs_stat(dir) then return on_dir(fallback) end
  -- About 30 ms, run in the background once per directory. The callback runs in a fast event, so
  -- the start (which needs the API) waits for the main loop and skips a buffer wiped in the meantime.
  local ok = pcall(vim.system, { "cargo", "locate-project", "--workspace", "--message-format", "plain" },
    { cwd = dir, text = true }, function(out)
      local manifest = out.code == 0 and vim.trim(out.stdout) or ""
      local root = manifest ~= "" and vim.fs.dirname(manifest) or fallback
      rust_root_cache[dir] = root or false
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then on_dir(root) end
      end)
    end)
  if not ok then on_dir(fallback) end
end

local function rust_reuse_client(client, config, bufnr)
  if client.name ~= config.name or client:is_stopped() then return false end
  if is_rust_library(bufnr) then
    if rust_last_root then
      local has_last = vim.iter(vim.lsp.get_clients({ name = "rust_analyzer" }))
        :any(function(c) return not c:is_stopped() and c.root_dir == rust_last_root end)
      if has_last then return client.root_dir == rust_last_root end
    end
    return true
  end
  return client.root_dir == config.root_dir
end

vim.api.nvim_create_autocmd({ "BufEnter", "LspAttach" }, {
  group = vim.api.nvim_create_augroup("rust_last_root", { clear = true }),
  callback = function(ev)
    if ev.buf ~= vim.api.nvim_get_current_buf() then return end
    local client = vim.lsp.get_clients({ bufnr = ev.buf, name = "rust_analyzer" })[1]
    if client then rust_last_root = client.root_dir end
  end,
})

-- A .rs file that no `mod` declaration reaches yet gets rust-analyzer's "unlinked-file" warning
-- and no analysis. When that warning arrives, the file is added to `linkedProjects` as a
-- standalone file, so it gets type checking, completion and hover against std (its `crate::`
-- paths and the crate's dependencies stay unresolved until it is declared with `mod`). Setting
-- `linkedProjects` turns off rust-analyzer's own project discovery, so the projects it would have
-- found are listed too: the root's Cargo.toml / rust-project.json, or when the root has neither
-- (a .git root), those one directory down, as rust-analyzer searches.
local function rust_manifests_in(dir)
  return vim.iter({ "Cargo.toml", "rust-project.json" })
    :map(function(name) return vim.fs.joinpath(dir, name) end)
    :filter(function(path) return vim.uv.fs_stat(path) ~= nil end)
    :totable()
end

local function rust_project_manifests(root)
  local manifests = rust_manifests_in(root)
  if #manifests > 0 then return manifests end
  for child, kind in vim.fs.dir(root) do
    if kind == "directory" and child ~= "target" and child:sub(1, 1) ~= "." then
      vim.list_extend(manifests, rust_manifests_in(vim.fs.joinpath(root, child)))
    end
  end
  return manifests
end

vim.lsp.config("rust_analyzer", {
  cmd = { "rust-analyzer" },
  filetypes = { "rust" },
  root_dir = rust_root_dir,
  reuse_client = rust_reuse_client,
  settings = {
    ["rust-analyzer"] = {
      checkOnSave = true,
      -- Keep check workers on P-cores instead of saturating all 22 threads on every save.
      check = { command = "check", workspace = true, extraEnv = { CARGO_BUILD_JOBS = "8" } },
      cargo = { features = "all", targetDir = true },
      -- Bound Salsa's syntax-tree cache and keep worker pools on fast P-cores.
      lru = { capacity = 64 },
      numThreads = 6,
      cachePriming = { numThreads = 4 },
      -- Neovim disables dynamic client file watching on Linux; use rust-analyzer's native watcher
      -- directly and ignore non-Rust subtrees in polyglot repositories.
      files = {
        watcher = "server",
        exclude = { ".git", "node_modules", ".venv", "dist", "build", ".direnv", ".cache" },
      },
      -- CodeLens is not enabled in this config.
      lens = { enable = false },
      -- Treesitter already highlights comments, strings, operators, and doc-comment injections;
      -- keep type/method/variable/parameter semantic tokens intact.
      semanticHighlighting = {
        comments = { enable = false },
        strings = { enable = false },
        operator = { enable = false },
        doc = { comment = { inject = { enable = false } } },
      },
    },
  },
})

-- Diagnostics come from rust-analyzer's pull requests or its pushes, so this watches the results.
vim.api.nvim_create_autocmd("DiagnosticChanged", {
  group = vim.api.nvim_create_augroup("rust_link_detached_files", { clear = true }),
  pattern = "*.rs",
  callback = function(ev)
    local unlinked = vim.iter(ev.data.diagnostics):any(function(d) return d.code == "unlinked-file" end)
    local client = unlinked and vim.lsp.get_clients({ bufnr = ev.buf, name = "rust_analyzer" })[1]
    if not (client and client.root_dir) then return end
    local file = vim.api.nvim_buf_get_name(ev.buf)
    local ra = client.settings["rust-analyzer"]
    ra.linkedProjects = ra.linkedProjects or rust_project_manifests(client.root_dir)
    -- A root with a manifest of its own is a whole workspace and already covers the manifest
    -- nearest the file. Listing a member's Cargo.toml next to it would load the workspace twice
    -- (rust-analyzer keys a workspace by the manifest it was loaded from).
    local nearest = #rust_manifests_in(client.root_dir) == 0
      and vim.fs.find({ "Cargo.toml", "rust-project.json" }, { upward = true, path = vim.fs.dirname(file) })[1]
      or nil
    local changed = false
    for _, path in ipairs(nearest and { nearest, file } or { file }) do
      if not vim.list_contains(ra.linkedProjects, path) then
        table.insert(ra.linkedProjects, path)
        changed = true
      end
    end
    if changed then
      -- rust-analyzer answers this by pulling the settings again and reloading its projects.
      client:notify("workspace/didChangeConfiguration", { settings = client.settings })
    end
  end,
})

-- Go (gopls, resolved from GOPATH; avoids the Mason copy, which Windows Device Guard can block)
local function get_gopls_cmd()
  local candidates = {
    vim.fn.expand("~/go/bin/gopls.exe"),
    vim.fn.expand("~/go/bin/gopls"),
    "C:\\Program Files\\Go\\bin\\gopls.exe",
    "gopls",
  }
  for _, cand in ipairs(candidates) do
    if vim.fn.filereadable(cand) == 1 or cand == "gopls" then
      return { cand }
    end
  end
  return { "gopls" }
end

vim.lsp.config("gopls", {
  cmd = get_gopls_cmd(),
  cmd_env = { GOMEMLIMIT = "1536MiB", GOMAXPROCS = "8" },
  filetypes = { "go", "gomod", "gowork", "gotmpl" },
  root_markers = { "go.mod", "go.work", ".git" },
  on_init = function(client)
    -- Explicitly clear semanticTokensProvider: gopls v0.25 changed semanticTokens default to true,
    -- whereas treesitter already highlights Go without a second LSP pass on every edit.
    if client.server_capabilities then client.server_capabilities.semanticTokensProvider = nil end
  end,
  -- The unusedparams, unusedvariable and unusedwrite analyses are on by default in gopls 0.24+.
  settings = {
    gopls = {
      completeUnimported = true,
      usePlaceholders = true,
      semanticTokens = false,
      memoryLimit = 1610612736, -- 1.5 GiB soft GC ceiling
      maxFileCacheBytes = 536870912, -- 512 MiB soft file cache cap
      fileWatcher = "fsnotify", -- native Linux inotify without Neovim dynamic watch bridge
      symbolScope = "workspace", -- search workspace packages instead of all deps + stdlib
      directoryFilters = {
        "-**/.git", "-**/node_modules", "-**/.venv",
        "-**/target", "-**/dist", "-**/build", "-**/.cache",
      },
      codelenses = {
        generate = false,
        regenerate_cgo = false,
        run_govulncheck = false,
        tidy = false,
        upgrade_dependency = false,
        vendor = false,
      },
    },
  },
})

-- Java (jdtls): per-project Eclipse workspace data dir (avoids full re-index when switching
-- projects) and OpenJDK 25 memory/startup flags (JEP 519 compact object headers, G1 string
-- deduplication + periodic heap uncommit, capped GC/JIT threads, optional Leyden AOT cache).
vim.lsp.config("jdtls", {
  cmd = function(dispatchers, config)
    local root = config.root_dir or vim.fn.getcwd()
    local cache_base = vim.fn.stdpath("cache") .. "/jdtls"
    local data_dir = cache_base .. "/workspaces/" .. vim.fn.sha256(root):sub(1, 16)
    vim.fs.mkdir(data_dir, { parents = true })
    local cmd = {
      "jdtls",
      "-data", data_dir,
      "--jvm-arg=-XX:+UseCompactObjectHeaders",
      "--jvm-arg=-XX:+UseG1GC",
      "--jvm-arg=-XX:+UseStringDeduplication",
      "--jvm-arg=-XX:G1PeriodicGCInterval=60000",
      "--jvm-arg=-Xms256m",
      "--jvm-arg=-Xmx2g",
      "--jvm-arg=-XX:SoftMaxHeapSize=1g",
      "--jvm-arg=-XX:MaxMetaspaceSize=512m",
      "--jvm-arg=-XX:ActiveProcessorCount=6",
    }
    local aot_cache = cache_base .. "/jdtls.aot"
    if vim.uv.fs_stat(aot_cache) then
      cmd[#cmd + 1] = "--jvm-arg=-XX:AOTCache=" .. aot_cache
    end
    return vim.lsp.rpc.start(cmd, dispatchers, { cwd = root })
  end,
  filetypes = { "java" },
  root_markers = { "pom.xml", "build.gradle", "build.gradle.kts", ".git", "settings.gradle", "settings.gradle.kts" },
  settings = {
    java = {
      maxConcurrentBuilds = 4,
      telemetry = { enabled = false },
      configuration = { updateBuildConfiguration = "interactive" },
      signatureHelp = { enabled = true },
      contentProvider = { preferred = "fernflower" },
      referencesCodeLens = { enabled = false },
      implementationsCodeLens = { enabled = false },
      inlayHints = { parameterNames = { enabled = "none" } },
      eclipse = { downloadSources = false },
      maven = { downloadSources = false },
      import = {
        exclusions = {
          "**/node_modules/**",
          "**/.metadata/**",
          "**/archetype-resources/**",
          "**/META-INF/maven/**",
          "**/target/**",
          "**/build/**",
          "**/.gradle/**",
          "**/.git/**",
        },
      },
      completion = {
        favoriteStaticMembers = {
          "org.junit.Assert.*",
          "org.junit.jupiter.api.Assertions.*",
          "java.util.Objects.requireNonNull",
          "java.util.Objects.requireNonNullElse",
        },
        filteredTypes = { "com.sun.*", "io.micrometer.shaded.*", "java.awt.*", "jdk.*", "sun.*" },
      },
      sources = {
        organizeImports = { starThreshold = 9999, staticStarThreshold = 9999 },
      },
    },
  },
})

-- LaTeX (texlab)
vim.lsp.config("texlab", {
  cmd = { "texlab" },
  filetypes = { "tex", "plaintex", "bib" },
  root_markers = { ".latexmkrc", "latexmkrc", ".texlabroot", "texlabroot", "Tectonic.toml", ".git" },
})

-- TOML (taplo)
vim.lsp.config("taplo", {
  cmd = { "taplo", "lsp", "stdio" },
  filetypes = { "toml" },
  root_markers = { ".taplo.toml", "taplo.toml", ".git" },
})

vim.lsp.enable("tsgo")
vim.lsp.enable("oxlint")
vim.lsp.enable("clangd")
vim.lsp.enable("ty")
vim.lsp.enable({ "ruff", "pyright", "basedpyright", "pyrefly", "zuban" })
vim.lsp.enable("rust_analyzer")
vim.lsp.enable("gopls")
-- jdtls isn't always installed; enabling it anyway logs a failed start for every Java buffer.
if vim.fn.executable("jdtls") == 1 then vim.lsp.enable("jdtls") end
vim.lsp.enable("texlab")
vim.lsp.enable("taplo")

-- Neovim's built-in grr/gra/grn/gri/grt/grx make `gr` a prefix, so `gr` below would wait out
-- 'timeoutlen' before firing. None of them are used here, so drop them to make `gr` immediate.
for _, lhs in ipairs({ "grr", "gra", "grn", "gri", "grt", "grx" }) do
  for _, mode in ipairs({ "n", "x" }) do
    pcall(vim.keymap.del, mode, lhs)
  end
end

-- Reclaim RAM from idle LSP clients in polyglot repositories: if a client has zero attached
-- buffers for 5 minutes (e.g. a Python file was closed while continuing in Rust), stop it cleanly.
local LSP_IDLE_TIMEOUT_MS = 5 * 60 * 1000
local lsp_idle_timers = {} ---@type table<integer, uv.uv_timer_t>
local function cancel_lsp_idle_timer(client_id)
  local t = lsp_idle_timers[client_id]
  if t then
    lsp_idle_timers[client_id] = nil
    pcall(t.stop, t)
    if not t:is_closing() then pcall(t.close, t) end
  end
end

local lsp_attach_group = vim.api.nvim_create_augroup("LspAttachConfig", { clear = true })
vim.api.nvim_create_autocmd("LspAttach", {
  group = lsp_attach_group,
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client then return end
    cancel_lsp_idle_timer(client.id)
    local bufnr = args.buf
    -- Keep LSP clients off large buffers (see BinaryGuard).
    if vim.b[bufnr].large_file then
      vim.schedule(function() vim.lsp.buf_detach_client(bufnr, args.data.client_id) end)
      return
    end
    vim.keymap.set("n", { "gd", "<C-]>" }, vim.lsp.buf.definition, { buf = bufnr, silent = true, desc = "LSP Go to Definition" })

    local function show_references()
      local ok, fzf = pcall(require, "fzf-lua")
      if ok then
        -- jump1 = false: always list the references instead of jumping when there is just one.
        fzf.lsp_references({ jump1 = false })
      else
        vim.lsp.buf.references()
      end
    end

    vim.keymap.set("n", "gr", show_references, { buf = bufnr, silent = true, desc = "LSP Go to References (fzf-lua)" })
    vim.keymap.set("n", { "gh", "<leader>k" }, vim.lsp.buf.hover, { buf = bufnr, silent = true, desc = "LSP Hover Documentation" })
    vim.keymap.set("n", "<leader>ca", vim.lsp.buf.code_action, { buf = bufnr, silent = true, desc = "Code Action" })
    vim.keymap.set("n", "<leader>rn", vim.lsp.buf.rename, { buf = bufnr, silent = true, desc = "Rename Symbol" })
  end,
})

vim.api.nvim_create_autocmd("LspDetach", {
  group = lsp_attach_group,
  callback = function(args)
    local client_id = args.data.client_id
    vim.schedule(function()
      local client = vim.lsp.get_client_by_id(client_id)
      if not client or client:is_stopped() then
        cancel_lsp_idle_timer(client_id)
        return
      end
      if next(client.attached_buffers) ~= nil then return end
      cancel_lsp_idle_timer(client_id)
      local timer = assert(vim.uv.new_timer())
      lsp_idle_timers[client_id] = timer
      timer:start(LSP_IDLE_TIMEOUT_MS, 0, vim.schedule_wrap(function()
        cancel_lsp_idle_timer(client_id)
        local c = vim.lsp.get_client_by_id(client_id)
        if c and not c:is_stopped() and next(c.attached_buffers) == nil then
          c:stop()
        end
      end))
    end)
  end,
})

-- =========================================================================
-- TOOL PROGRESS (bottom-right, next to LSP progress)
-- =========================================================================
-- Work that never arrives as LSP $/progress (formatters, diagnostic re-checks, conversions, plugin
-- updates) is drawn through noice's LSP progress view, so it looks like rust-analyzer's "cargo
-- check" lines: "<message> ⠋ <title> <tool>" while running, then "✔ <title> <tool>" (or "✗ ...")
-- for a moment.
local progress_group = vim.api.nvim_create_augroup("ToolProgress", { clear = true })
local progress_items = {} ---@type table<integer, table>
local progress_seq = 0
local progress_timer = nil

local PROGRESS_FAILED_FORMAT = {
  { "✗ ", hl_group = "DiagnosticError" },
  { "{data.progress.title} ", hl_group = "NoiceLspProgressTitle" },
  { "{data.progress.client} ", hl_group = "NoiceLspProgressClient" },
}

--- Return noice's message modules (the ones its own LSP progress uses), or nil until noice has
--- loaded.
---@return table?
local function noice_progress()
  if not package.loaded["noice"] then return nil end
  local ok, api = pcall(function()
    return {
      Message = require("noice.message"),
      Manager = require("noice.message.manager"),
      Format = require("noice.text.format"),
      Router = require("noice.message.router"),
      opts = require("noice.config").options.lsp.progress,
    }
  end)
  return ok and api or nil
end

local function render_progress(item)
  local noice = noice_progress()
  if not noice then return nil end
  item.msg = item.msg or noice.Message("lsp", "progress")
  item.msg.opts.progress = { client = item.client, title = item.title, message = item.message }
  local format = item.state == "running" and noice.opts.format
    or item.state == "done" and noice.opts.format_done
    or vim.deepcopy(PROGRESS_FAILED_FORMAT)
  noice.Manager.add(noice.Format.format(item.msg, format))
  return noice
end

local function remove_progress(item)
  progress_items[item.id] = nil
  local noice = noice_progress()
  if noice and item.msg then noice.Manager.remove(item.msg) end
end

--- Re-render running lines so their spinners animate, as noice does for LSP progress.
local function progress_tick()
  local running = false
  for _, item in pairs(progress_items) do
    if item.state == "running" then
      running = true
      render_progress(item)
    end
  end
  if not running and progress_timer then
    progress_timer:stop()
    progress_timer:close()
    progress_timer = nil
  end
end

local ProgressHandle = {}
ProgressHandle.__index = ProgressHandle

local function settle_progress(item, state, opts, linger_ms)
  if item.state ~= "running" then return end
  item.state = state
  for k, v in pairs(opts or {}) do item[k] = v end
  render_progress(item)
  vim.defer_fn(function() remove_progress(item) end, linger_ms)
end

--- Show "✔ <title> <tool>" for a moment, then remove the line.
---@param opts? {title?: string, linger?: integer}
function ProgressHandle:finish(opts)
  settle_progress(self, "done", opts, opts and opts.linger or 1500)
end

--- Show "✗ <title> <tool>" a little longer, because noice's mini view hides any line 2s after its
--- last update.
---@param opts? {title?: string, linger?: integer}
function ProgressHandle:fail(opts)
  settle_progress(self, "failed", opts, opts and opts.linger or 2000)
end

--- Remove the line without a result (the work was superseded or abandoned).
function ProgressHandle:cancel()
  if self.state ~= "running" then return end
  self.state = "cancelled"
  remove_progress(self)
end

local Tool_Progress = {}
_G.Tool_Progress = Tool_Progress

--- Start a bottom-right progress line: "<message> ⠋ <title> <tool>".
---@param opts {client: string, title: string, message?: string}
---@return table handle Handle with :finish(), :fail(), and :cancel()
function Tool_Progress.start(opts)
  progress_seq = progress_seq + 1
  local item = setmetatable({ id = progress_seq, state = "running", client = opts.client, title = opts.title, message = opts.message }, ProgressHandle)
  progress_items[item.id] = item
  local noice = render_progress(item)
  -- Draw it now: callers may block Neovim next (synchronous format-on-save, jupytext), and the line
  -- should show meanwhile.
  if noice and not vim.in_fast_event() then pcall(noice.Router.update) end
  if not progress_timer then
    local interval = noice and noice.opts.throttle or 100
    progress_timer = vim.uv.new_timer()
    progress_timer:start(interval, interval, vim.schedule_wrap(progress_tick))
  end
  return item
end

-- Formatter configs: cache where each project's formatter configs live (scanned in the background,
-- rescanned when files are created) and show each one found as a progress line. See
-- lua/format_configs.lua.
require("format_configs").setup()

-- Diagnostic re-checks. After an edit, servers recompute diagnostics without reporting $/progress
-- (texlab takes ~0.3s), so track each one: pull
-- servers by their textDocument/diagnostic requests, push servers from didChange until they
-- publish for that file. Only checks still running after CHECK_DELAY_MS show up (clangd, gopls,
-- and taplo answer instantly), and none appear mid-insert.
local CHECK_DELAY_MS = 300
local CHECK_TIMEOUT_MS = 6000
-- rust-analyzer publishes only after cargo check, which it already reports itself. ty and the other
-- Python type checkers (plus oxlint) re-check on every edit, so their indicator would flash constantly.
local CHECK_SKIP = { rust_analyzer = true, oxlint = true, ty = true, pyright = true, basedpyright = true, pyrefly = true, zuban = true }
local lsp_checks = {} ---@type table<string, table>
local lsp_published = {} ---@type table<string, boolean> push server has published for this buffer
local lsp_answers = {} ---@type table<integer, boolean> push server has answered an edit with a publish
local lsp_unanswered = {} ---@type table<integer, boolean> push server never answers edits: stop tracking it
local lsp_supports_pull = {} ---@type table<integer, boolean> cached textDocument/diagnostic support per client

local function check_key(client_id, buf)
  return client_id .. ":" .. buf
end

local function end_check(key, completed)
  local check = lsp_checks[key]
  if not check then return end
  lsp_checks[key] = nil
  if not check.handle then return end
  if completed then
    check.handle:finish({ title = "Checked " .. check.handle.message, linger = 500 })
  else
    check.handle:cancel()
  end
end

local function show_check(key)
  local check = lsp_checks[key]
  if not check or check.handle then return end
  local wait = CHECK_DELAY_MS - (vim.uv.now() - check.started)
  if wait > 0 then
    vim.defer_fn(function() show_check(key) end, wait)
    return
  end
  -- Skip mid-insert; InsertLeave picks the check up.
  if vim.fn.mode():match("^[iR]") then return end
  local client = vim.lsp.get_client_by_id(check.client_id)
  if not client or not vim.api.nvim_buf_is_valid(check.buf) then return end
  check.handle = Tool_Progress.start({
    client = client.name,
    title = "Checking",
    message = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(check.buf), ":t"),
  })
end

local function begin_check(client_id, buf)
  local key = check_key(client_id, buf)
  local check = lsp_checks[key]
  if check then return check end
  check = { client_id = client_id, buf = buf, started = vim.uv.now(), pulls = {} }
  lsp_checks[key] = check
  show_check(key)
  vim.defer_fn(function()
    if lsp_checks[key] ~= check then return end
    if not check.pull and not lsp_answers[client_id] then lsp_unanswered[client_id] = true end
    end_check(key, false)
  end, CHECK_TIMEOUT_MS)
  return check
end

vim.api.nvim_create_autocmd("LspRequest", {
  group = progress_group,
  callback = function(ev)
    local req = ev.data.request
    if req.method ~= "textDocument/diagnostic" then return end
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if not client or CHECK_SKIP[client.name] then return end
    local buf = req.bufnr or ev.buf
    if req.type == "pending" then
      local check = begin_check(client.id, buf)
      check.pull = true
      check.pulls[ev.data.request_id] = true
      return
    end
    local key = check_key(client.id, buf)
    local check = lsp_checks[key]
    if not check then return end
    check.pulls[ev.data.request_id] = nil
    check.completed = check.completed or req.type == "complete"
    -- A cancelled pull is re-sent right away, so finish only once nothing is pending after this
    -- tick.
    vim.schedule(function()
      if lsp_checks[key] == check and next(check.pulls) == nil then end_check(key, check.completed) end
    end)
  end,
})

vim.api.nvim_create_autocmd("LspNotify", {
  group = progress_group,
  callback = function(ev)
    if ev.data.method ~= "textDocument/didChange" then return end
    local cid = ev.data.client_id
    if lsp_unanswered[cid] or lsp_supports_pull[cid] then return end
    local client = vim.lsp.get_client_by_id(cid)
    if not client or CHECK_SKIP[client.name] then return end
    -- Pull servers are tracked above; cache capability check per client to avoid per-keystroke lookups.
    if lsp_supports_pull[cid] == nil then
      lsp_supports_pull[cid] = client:supports_method("textDocument/diagnostic")
      if lsp_supports_pull[cid] then return end
    end
    local uri = vim.tbl_get(ev.data, "params", "textDocument", "uri")
    if not uri then return end
    local buf = vim.uri.to_buf(uri)
    if lsp_published[check_key(cid, buf)] then begin_check(cid, buf) end
  end,
})

local publish_diagnostics = vim.lsp.handlers["textDocument/publishDiagnostics"]
vim.lsp.handlers["textDocument/publishDiagnostics"] = function(err, result, ctx, ...)
  if result and result.uri then
    local key = check_key(ctx.client_id, vim.uri.to_buf(result.uri))
    lsp_published[key] = true
    if lsp_checks[key] then lsp_answers[ctx.client_id] = true end
    end_check(key, true)
  end
  return publish_diagnostics(err, result, ctx, ...)
end

vim.api.nvim_create_autocmd("InsertLeave", {
  group = progress_group,
  callback = function()
    for key in pairs(lsp_checks) do show_check(key) end
  end,
})

vim.api.nvim_create_autocmd("LspDetach", {
  group = progress_group,
  callback = function(ev)
    local key = check_key(ev.data.client_id, ev.buf)
    lsp_published[key] = nil
    lsp_supports_pull[ev.data.client_id] = nil
    end_check(key, false)
  end,
})

-- Track lazy.nvim runs, including the daily background update check that is otherwise silent
-- (`checker.notify = false`).
local lazy_runs = {}
local lazy_titles = {
  Check = { "Checking for plugin updates" },
  Install = { "Installing plugins", "Plugins installed" },
  Update = { "Updating plugins", "Plugins updated" },
  Sync = { "Syncing plugins", "Plugins synced" },
  Clean = { "Cleaning plugins", "Plugins cleaned" },
  Restore = { "Restoring plugins", "Plugins restored" },
  Build = { "Building plugins", "Plugins built" },
}
for op, titles in pairs(lazy_titles) do
  vim.api.nvim_create_autocmd("User", {
    group = progress_group,
    pattern = "Lazy" .. op .. "Pre",
    callback = function()
      if lazy_runs[op] then lazy_runs[op]:cancel() end
      lazy_runs[op] = Tool_Progress.start({ client = "lazy.nvim", title = titles[1] })
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = progress_group,
    pattern = "Lazy" .. op,
    callback = function()
      local run = lazy_runs[op]
      lazy_runs[op] = nil
      if not run then return end
      local done = titles[2]
      if op == "Check" then
        local updates = 0
        for _, plugin in pairs(require("lazy.core.config").plugins) do
          if plugin._.updates then updates = updates + 1 end
        end
        done = updates == 0 and "Plugins up to date" or ("%d plugin update%s available"):format(updates, updates == 1 and "" or "s")
      end
      run:finish({ title = done })
    end,
  })
end

-- =========================================================================
-- 4. CORE EDITOR SETTINGS, AUTOCMDS, AND GUARDS
-- =========================================================================
vim.opt.termguicolors = true
vim.opt.equalalways = false
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.signcolumn = "yes"
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.softtabstop = 4
vim.opt.expandtab = true
vim.opt.smarttab = true
-- No cursor blinking in any mode; Terminal mode gets a vertical bar (`ver25`) instead of a block.
vim.opt.guicursor = "a:blinkon0,t:ver25-TermCursor"
vim.opt.confirm = true
vim.opt.clipboard = "unnamedplus"
vim.opt.keymodel = "startsel,stopsel"
vim.opt.selectmode = "key,mouse"
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.undofile = true -- Persist undo history across sessions.
vim.opt.undolevels = 10000
vim.opt.scrolloff = 8
vim.opt.scrolloffpad = 1
vim.opt.sidescrolloff = 8
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.opt.switchbuf = "useopen,uselast"
vim.opt.shortmess:append("u")
vim.opt.previewpopup = "border:rounded"
vim.opt.cursorline = true
vim.opt.inccommand = "split"
vim.opt.mouse = "a"
vim.opt.fillchars:append({ eob = " " })
vim.opt.list = true
-- Render tabs as plain space: tab-indented code would otherwise show a marker per level.
vim.opt.listchars = { tab = "  ", trail = "·", nbsp = "␣" }
vim.opt.autoread = true
-- 'blank' is excluded so empty or untitled placeholder windows are not saved.
vim.opt.sessionoptions = { "buffers", "curdir", "folds", "help", "tabpages", "winsize", "winpos", "terminal" }

-- Python indentation (PEP 8: 4-space indent, 4 more spaces for continuation lines)
vim.g.python_indent = {
  open_paren = "shiftwidth()",
  nested_paren = "shiftwidth()",
  ["continue"] = "shiftwidth()",
  closed_paren_align_last_line = false,
}
vim.g.pyindent_open_paren = "shiftwidth()"
vim.g.pyindent_nested_paren = "shiftwidth()"
vim.g.pyindent_continue = "shiftwidth()"

vim.diagnostic.config({
  float = {
    focusable = false,
    style = "minimal",
    border = "rounded",
    source = "always",
    header = { " Diagnostics", "Bold" },
    prefix = function(diagnostic)
      if diagnostic.severity == vim.diagnostic.severity.ERROR then
        return "󰅚 ", "DiagnosticSignError"
      elseif diagnostic.severity == vim.diagnostic.severity.WARN then
        return "󰀦 ", "DiagnosticSignWarn"
      elseif diagnostic.severity == vim.diagnostic.severity.INFO then
        return "󰋼 ", "DiagnosticSignInfo"
      else
        return "󰌵 ", "DiagnosticSignHint"
      end
    end,
  },
  -- Show all diagnostics for the current line as wrapped virtual lines, and errors inline on other
  -- lines (current_line = false avoids duplicating the current line's errors).
  virtual_lines = { current_line = true, overflow = "wrap" },
  virtual_text = { severity = vim.diagnostic.severity.ERROR, current_line = false },
  signs = true,
  underline = true,
  update_in_insert = false,
})

vim.api.nvim_create_autocmd({ "TextYankPost", "TextPutPost" }, {
  group = vim.api.nvim_create_augroup("YankHighlight", { clear = true }),
  callback = function() vim.hl.hl_op({ timeout = 150 }) end,
})

-- Keep the file explorer and Aerial at consistent widths across splits and resizes.
local function fix_sidebar_widths()
  local tree_win = nil
  local aerial_win = nil
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(win) then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" then
        local buf = vim.api.nvim_win_get_buf(win)
        local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
        if ft == "snacks_layout_box" then
          tree_win = win
        elseif ft == "aerial" then
          aerial_win = win
        end
      end
    end
  end

  if tree_win and vim.api.nvim_win_is_valid(tree_win) then
    pcall(vim.api.nvim_win_resize, tree_win, 35, -1, { anchor = "left" })
    pcall(vim.api.nvim_set_option_value, "winfixwidth", true, { win = tree_win })
    pcall(vim.api.nvim_set_option_value, "winpinned", true, { win = tree_win })
    local picker = _G.Explorer_Get and _G.Explorer_Get()
    if picker and picker.layout and picker.layout:valid() then
      pcall(function() picker.layout:update() end)
    end
  end
  if aerial_win and vim.api.nvim_win_is_valid(aerial_win) then
    pcall(vim.api.nvim_win_resize, aerial_win, 35, -1, { anchor = "right" })
    pcall(vim.api.nvim_set_option_value, "winfixwidth", true, { win = aerial_win })
    pcall(vim.api.nvim_set_option_value, "winpinned", true, { win = aerial_win })
  end
end

_G.Fix_Sidebar_Widths = fix_sidebar_widths

local sidebar_group = vim.api.nvim_create_augroup("SidebarWidths", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = sidebar_group,
  pattern = { "snacks_layout_box", "aerial" },
  desc = "Pin Explorer and Aerial sidebars so :only does not close them",
  callback = function(args)
    for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
        pcall(vim.api.nvim_set_option_value, "winpinned", true, { win = win })
      end
    end
  end,
})
vim.api.nvim_create_autocmd({ "VimResized" }, {
  group = sidebar_group,
  desc = "Preserve fixed sidebar width ratio for Explorer and Aerial",
  callback = function()
    vim.schedule(fix_sidebar_widths)
  end,
})

-- Layout guard: when the last normal buffer closes, keep the sidebars from taking over the layout
-- or being corrupted. Unlisted scratch/float buffers are skipped and bursts coalesce into one pass.
local layout_guard_group = vim.api.nvim_create_augroup("SafeBufferLayoutGuard", { clear = true })
local layout_guard_pending = false
vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = layout_guard_group,
  callback = function(ev)
    if not vim.bo[ev.buf].buflisted or layout_guard_pending then return end
    layout_guard_pending = true
    vim.schedule(function()
      layout_guard_pending = false
      local has_normal_win = false
      local aerial_win = nil
      local tree_win = nil

      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(win) then
          local cfg = vim.api.nvim_win_get_config(win)
          if cfg.relative == "" then
            local b = vim.api.nvim_win_get_buf(win)
            local ft = vim.api.nvim_get_option_value("filetype", { buf = b })
            if ft == "snacks_layout_box" then
              tree_win = win
            elseif ft == "aerial" then
              aerial_win = win
            elseif ft ~= "terminals" and ft ~= "trouble" and ft ~= "alpha" then
              has_normal_win = true
            end
          end
        end
      end

      -- If all normal windows were destroyed, collapse Aerial immediately.
      if not has_normal_win and aerial_win and vim.api.nvim_win_is_valid(aerial_win) then
        pcall(function() require("aerial").close() end)
      end

      -- If the explorer is left with no normal window beside it, recreate the code window, so
      -- opening files never splits or crushes the sidebar.
      if not has_normal_win and tree_win and vim.api.nvim_win_is_valid(tree_win) then
        vim.api.nvim_win_call(tree_win, function()
          vim.cmd("rightbelow vnew")
          local new_win = vim.api.nvim_get_current_win()
          pcall(vim.api.nvim_set_option_value, "winfixwidth", false, { win = new_win })
          local picker = _G.Explorer_Get and _G.Explorer_Get()
          if picker then picker.main = new_win end
        end)
      end

      if _G.Fix_Sidebar_Widths then
        _G.Fix_Sidebar_Widths()
      end
    end)
  end,
})

-- =========================================================================
-- TREESITTER: HIGHLIGHTING AND PRUNED INJECTION QUERIES
-- =========================================================================
-- Start treesitter for each buffer. The autocmd is defined here, at top level, so it runs before
-- Neovim's own `syntaxset` FileType autocmd (set up after init.lua), which skips the regex syntax
-- file once b:ts_highlight is set. Started after it, from a VeryLazy plugin config, treesitter only
-- cleared a regex syntax that had just been loaded: 2-25 ms of wasted work on every file open, most
-- for CSS, Java and Rust. Large files (see BinaryGuard) get neither engine: b:ts_highlight = false
-- is enough to keep `syntaxset` from loading the regex syntax.
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("TreesitterStart", { clear = true }),
  callback = function(args)
    if vim.b[args.buf].large_file then
      vim.b[args.buf].ts_highlight = false
      return
    end
    pcall(vim.treesitter.start, args.buf)
  end,
})

-- nvim-treesitter's JavaScript and TypeScript injection queries include patterns for languages that
-- have no parser here (styled, graphql, regex, angular and others). They can never inject anything,
-- yet they were about half the injection-query compile time of the first JS, TS or TSX file of a
-- session (TSX: 130 ms, 70 ms without them; JS: 52 ms, 22 ms). A copy without those patterns, kept
-- under stdpath("cache"), comes first on the runtimepath and so replaces the original. It is
-- rebuilt when nvim-treesitter updates the query, when the installed parsers change (a parser added
-- later gets its injections back) and when Neovim is upgraded. Remove the folder to force a
-- rebuild.
local TS_INSTALL_DIR = vim.fn.stdpath("data") .. "/site"
local PRUNED_QUERY_DIR = vim.fn.stdpath("cache") .. "/ts-pruned"
-- Query folders to prune, each with a parser that can compile its injections on their own. Only a
-- file without an `; inherits:` line can be replaced: Neovim also reads that line from the original
-- it shadows, so the inherited queries would be compiled twice. That rules out typescript, tsx and
-- javascript; ecma, the base they share, holds nearly all of the dead patterns.
local PRUNED_INJECTIONS = {
  ecma = "javascript",
  jsx = "javascript",
}

--- Return the byte ranges of a query's top-level patterns, each including any quantifier or
--- capture after its closing bracket. Strings and `;` comments are skipped.
---@param src string Query source
---@return integer[][] ranges `{ first, last }` pairs, 1-based and inclusive
local function query_pattern_ranges(src)
  local ranges, depth, first, i, n = {}, 0, nil, 1, #src
  while i <= n do
    local c = src:sub(i, i)
    if c == ";" then
      i = src:find("\n", i, true) or n
    elseif c == '"' then
      i = i + 1
      while i <= n and src:sub(i, i) ~= '"' do
        if src:sub(i, i) == "\\" then i = i + 1 end
        i = i + 1
      end
    elseif c == "(" or c == "[" then
      if depth == 0 then first = i end
      depth = depth + 1
    elseif c == ")" or c == "]" then
      depth = depth - 1
      if depth == 0 then
        local last = i
        while true do
          local tail = src:match("^[ \t]*[*+?]?[ \t]*@[%w_.%-]+", last + 1) or src:match("^[*+?]", last + 1)
          if not tail then break end
          last = last + #tail
        end
        ranges[#ranges + 1] = { first, last }
        i = last
      end
    end
    i = i + 1
  end
  return ranges
end

--- Whether a parser exists for an injected language, resolved the way Neovim resolves injections:
--- the name itself, then the language registered for it as a filetype.
---@param name string Language from a `#set! injection.language` directive
---@return boolean
local function injection_has_parser(name)
  local function has_parser(lang)
    return lang ~= nil and #vim.api.nvim_get_runtime_file("parser/" .. lang .. ".*", false) > 0
  end
  local lang = name:lower():gsub("%-", "_")
  return has_parser(lang) or has_parser(vim.treesitter.language.get_lang(lang))
end

--- Remove the patterns that inject a language with no parser. A pattern that takes its language
--- from the text (an @injection.language capture) stays, since that is only known when it matches.
---@param src string Query source
---@return string
local function prune_injections(src)
  local parts, kept_from = {}, 1
  for _, range in ipairs(query_pattern_ranges(src)) do
    local pattern = src:sub(range[1], range[2])
    local lang = pattern:match('#set!%s+injection%.language%s+"([^"]+)"')
    if lang and not pattern:find("@injection.language", 1, true) and not injection_has_parser(lang) then
      parts[#parts + 1] = src:sub(kept_from, range[1] - 1)
      kept_from = range[2] + 1
    end
  end
  parts[#parts + 1] = src:sub(kept_from)
  return table.concat(parts)
end

--- Whether a query starts with an `; inherits:` modeline (only its leading `;` lines count).
---@param src string Query source
---@return boolean
local function query_inherits(src)
  for line in vim.gsplit(src, "\n", { plain = true }) do
    if not line:find("^;") then return false end
    if line:find("^;+%s*inherits") then return true end
  end
  return false
end

--- Rebuild the pruned copies when their sources, the installed parsers or Neovim have changed.
--- A copy is written only when it drops something and still compiles; otherwise the original query
--- is used.
local function refresh_pruned_queries()
  -- This runs on every launch, so it only stats files: the Neovim binary's mtime stands in for its
  -- version (vim.version() costs about 2 ms), and the install folder lists the added parsers (those
  -- bundled with Neovim change only with the binary).
  local nvim = vim.uv.fs_stat(vim.v.progpath)
  local stamp_lines = { "v1", nvim and tostring(nvim.mtime.sec) or "-" }
  for name in vim.spairs(PRUNED_INJECTIONS) do
    local stat = vim.uv.fs_stat(TS_INSTALL_DIR .. "/queries/" .. name .. "/injections.scm")
    stamp_lines[#stamp_lines + 1] = name .. " " .. (stat and ("%d.%d %d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size) or "-")
  end
  local parsers = {}
  for name in vim.fs.dir(TS_INSTALL_DIR .. "/parser") do parsers[#parsers + 1] = name end
  table.sort(parsers)
  stamp_lines[#stamp_lines + 1] = table.concat(parsers, " ")
  local stamp = table.concat(stamp_lines, "\n")

  local stamp_path = PRUNED_QUERY_DIR .. "/stamp"
  local file = io.open(stamp_path, "r")
  local previous = file and file:read("*a")
  if file then file:close() end
  if previous == stamp then return end

  for name, lang in pairs(PRUNED_INJECTIONS) do
    local out_path = PRUNED_QUERY_DIR .. "/queries/" .. name .. "/injections.scm"
    file = io.open(TS_INSTALL_DIR .. "/queries/" .. name .. "/injections.scm", "r")
    local src = file and file:read("*a")
    if file then file:close() end
    local pruned = src and not query_inherits(src) and prune_injections(src)
    if pruned and pruned ~= src and pcall(vim.treesitter.query.parse, lang, pruned) then
      vim.fs.mkdir(vim.fs.dirname(out_path), { parents = true })
      file = assert(io.open(out_path, "w"))
      file:write(pruned)
      file:close()
    else
      vim.uv.fs_unlink(out_path)
    end
  end
  -- A copy of a folder no longer listed above would keep shadowing its original.
  for name in vim.fs.dir(PRUNED_QUERY_DIR .. "/queries") do
    if not PRUNED_INJECTIONS[name] then
      vim.uv.fs_unlink(PRUNED_QUERY_DIR .. "/queries/" .. name .. "/injections.scm")
    end
  end
  vim.fs.mkdir(PRUNED_QUERY_DIR, { parents = true })
  file = assert(io.open(stamp_path, "w"))
  file:write(stamp)
  file:close()
end

-- Added here, after lazy.nvim's setup (which resets the runtimepath) and nvim-treesitter's (which
-- puts its install folder first), so the copies come before the originals.
if pcall(refresh_pruned_queries) then
  vim.opt.rtp:prepend(PRUNED_QUERY_DIR)
end

-- =========================================================================
-- EXTERNAL FILE CHANGES AND DELETIONS
-- =========================================================================
local deleted_buffers_notified = {}
local external_file_group = vim.api.nvim_create_augroup("ExternalFileWatch", { clear = true })

-- Handle files modified or deleted on disk while they are open.
vim.api.nvim_create_autocmd("FileChangedShell", {
  group = external_file_group,
  pattern = "*",
  callback = function(args)
    local bufnr = args.buf
    local file = args.file
    local fname = vim.fn.fnamemodify(file, ":t")

    if vim.v.fcs_reason == "deleted" then
      -- An empty v:fcs_choice tells Neovim the event is handled. This suppresses the blocking
      -- E211 (file no longer available) prompt and avoids errors in bufferline.
      vim.v.fcs_choice = ""
      if not deleted_buffers_notified[bufnr] then
        deleted_buffers_notified[bufnr] = true
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(bufnr) then
            vim.notify(
              string.format("File '%s' was deleted on disk. Buffer kept in memory (use :w to recreate or <leader>w to close).", fname),
              vim.log.levels.WARN,
              { title = "File Deleted on Disk" }
            )
          end
        end)
      end
    elseif vim.v.fcs_reason == "changed" then
      vim.v.fcs_choice = "reload"
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then
          vim.notify(
            string.format("File '%s' changed on disk. Automatically reloaded.", fname),
            vim.log.levels.INFO,
            { title = "File Reloaded" }
          )
        end
      end)
    elseif vim.v.fcs_reason == "conflict" then
      vim.v.fcs_choice = "ask"
    elseif vim.v.fcs_reason == "time" or vim.v.fcs_reason == "mode" then
      vim.v.fcs_choice = "reload"
    end
  end,
})

-- Reset the notified state when the file is written or the buffer is removed.
vim.api.nvim_create_autocmd({ "BufWritePost", "BufWipeout", "BufDelete" }, {
  group = external_file_group,
  pattern = "*",
  callback = function(args)
    deleted_buffers_notified[args.buf] = nil
  end,
})

-- =========================================================================
-- JUPYTEXT: .ipynb notebooks are edited as py:percent scripts
-- =========================================================================
local jupytext_group = vim.api.nvim_create_augroup("JupytextSync", { clear = true })

local function get_jupytext_cmd(sub_args)
  local local_bin = vim.fn.expand("~/.local/bin/jupytext")
  local cmd = {}
  if vim.fn.executable("jupytext") == 1 then
    table.insert(cmd, "jupytext")
  elseif vim.fn.executable(local_bin) == 1 then
    table.insert(cmd, local_bin)
  elseif vim.fn.executable("uvx") == 1 then
    table.insert(cmd, "uvx")
    table.insert(cmd, "jupytext")
  else
    table.insert(cmd, local_bin)
  end
  for _, arg in ipairs(sub_args) do
    table.insert(cmd, arg)
  end
  return cmd
end

--- Run a command synchronously, keeping stdout and stderr separate, so stderr warnings never leak
--- into buffer content.
local function run_sync(cmd, stdin)
  local ok, res = pcall(function() return vim.system(cmd, { text = true, stdin = stdin }):wait() end)
  if not ok then return 1, "", tostring(res) end
  return res.code, res.stdout or "", res.stderr or ""
end

local function get_nbconvert_cmd(file)
  local local_bin = vim.fn.expand("~/.local/bin/jupyter")
  if vim.fn.executable("jupyter") == 1 then
    return { "jupyter", "nbconvert", "--to", "notebook", "--nbformat", "4", "--inplace", file }
  elseif vim.fn.executable(local_bin) == 1 then
    return { local_bin, "nbconvert", "--to", "notebook", "--nbformat", "4", "--inplace", file }
  elseif vim.fn.executable("jupyter-nbconvert") == 1 then
    return { "jupyter-nbconvert", "--to", "notebook", "--nbformat", "4", "--inplace", file }
  elseif vim.fn.executable("uvx") == 1 then
    return { "uvx", "--from", "nbconvert", "jupyter-nbconvert", "--to", "notebook", "--nbformat", "4", "--inplace", file }
  else
    return { "jupyter", "nbconvert", "--to", "notebook", "--nbformat", "4", "--inplace", file }
  end
end

vim.api.nvim_create_autocmd({ "BufReadCmd" }, {
  group = jupytext_group,
  pattern = "*.ipynb",
  callback = function(args)
    local file = args.file
    local fname = vim.fn.fnamemodify(file, ":t")
    local cmd = get_jupytext_cmd({ "--to", "py:percent", "--output", "-", file })
    local progress = Tool_Progress.start({ client = "jupytext", title = "Converting", message = fname })
    local code, out, err = run_sync(cmd)
    if code ~= 0 or out == "" then
      progress:fail({ title = "Conversion failed: " .. fname })
      vim.notify("Jupytext failed to convert " .. fname .. ":\n" .. (err ~= "" and err or "Empty output"), vim.log.levels.WARN)

      vim.schedule(function()
        local nb_cmd_display = 'jupyter nbconvert --to notebook --nbformat 4 --inplace "' .. fname .. '"'
        local options = {
          "Run: " .. nb_cmd_display,
          "Cancel"
        }

        vim.ui.select(options, {
          prompt = "[Jupytext Error] Format version incompatible.\nPress ENTER to run nbconvert, ESC to cancel:",
        }, function(choice, idx)
          if idx == 1 then
            -- This runs after BufReadCmd has already returned, so the upgrade and retry can run
            -- asynchronously without freezing the UI, then populate the buffer atomically.
            vim.async.run(function()
              local conv_cmd = get_nbconvert_cmd(file)
              local upgrade = Tool_Progress.start({ client = "nbconvert", title = "Upgrading to nbformat 4", message = fname })
              local conv_ok, conv_res = vim.async.pawait(3, vim.system, conv_cmd, { text = true })
              vim.async.await(vim.schedule)
              local conv_code = conv_ok and conv_res.code or 1
              local conv_out = conv_ok and (conv_res.stdout or "") or ""
              local conv_err = conv_ok and (conv_res.stderr or "") or tostring(conv_res)
              if conv_code == 0 then
                upgrade:finish({ title = "Upgraded " .. fname .. " to nbformat 4" })
                local retry_cmd = get_jupytext_cmd({ "--to", "py:percent", "--output", "-", file })
                local retry = Tool_Progress.start({ client = "jupytext", title = "Converting", message = fname })
                local retry_ok, retry_res = vim.async.pawait(3, vim.system, retry_cmd, { text = true })
                vim.async.await(vim.schedule)
                local retry_code = retry_ok and retry_res.code or 1
                local retry_out = retry_ok and (retry_res.stdout or "") or ""
                local retry_err = retry_ok and (retry_res.stderr or "") or tostring(retry_res)
                if retry_code == 0 and retry_out ~= "" then
                  retry:finish({ title = "Converted " .. fname })
                  if vim.api.nvim_buf_is_valid(args.buf) then
                    -- Preserve the trailing empty line that vim.split(s, "\n") produced.
                    local text = vim.endswith(retry_out, "\n") and (retry_out .. "\n") or retry_out
                    vim.api.nvim_buf_set_lines(args.buf, 0, -1, false, text)
                    vim.bo[args.buf].filetype = "python"
                    vim.bo[args.buf].modified = false
                  end
                else
                  retry:fail({ title = "Conversion failed: " .. fname })
                  vim.notify("Jupytext conversion failed after upgrade: " .. retry_err, vim.log.levels.ERROR)
                end
              else
                upgrade:fail({ title = "Upgrade failed: " .. fname })
                vim.notify("nbconvert failed:\n" .. conv_err .. conv_out, vim.log.levels.ERROR)
              end
            end)
          else
            vim.notify("Notebook format upgrade cancelled.", vim.log.levels.WARN)
          end
        end)
      end)
      return
    end

    local raw_lines = vim.split(out, "\n", { trimempty = false })
    local lines = {}
    local in_frontmatter = false
    for i, line in ipairs(raw_lines) do
      if i == 1 and line == "# ---" then
        in_frontmatter = true
      elseif in_frontmatter and line == "# ---" then
        in_frontmatter = false
      elseif not in_frontmatter then
        table.insert(lines, line)
      end
    end
    while #lines > 0 and lines[1] == "" do
      table.remove(lines, 1)
    end

    vim.api.nvim_buf_set_lines(args.buf, 0, -1, false, lines)
    vim.bo[args.buf].filetype = "python"
    vim.bo[args.buf].modified = false
    progress:finish({ title = "Converted " .. fname })
  end,
})

vim.api.nvim_create_autocmd({ "BufWriteCmd" }, {
  group = jupytext_group,
  pattern = "*.ipynb",
  callback = function(args)
    local file = args.file
    local lines = vim.api.nvim_buf_get_lines(args.buf, 0, -1, false)
    local content = table.concat(lines, "\n")
    local cmd = get_jupytext_cmd({ "--from", "py:percent", "--to", "ipynb", "--output", file, "-" })
    local fname = vim.fn.fnamemodify(file, ":t")
    local progress = Tool_Progress.start({ client = "jupytext", title = "Saving", message = fname })
    local code, _, err = run_sync(cmd, content)
    if code ~= 0 then
      progress:fail({ title = "Save failed: " .. fname })
      vim.notify("Jupytext failed to save " .. file .. ": " .. err, vim.log.levels.ERROR)
      return
    end
    vim.bo[args.buf].modified = false
    progress:finish({ title = "Saved " .. fname })
  end,
})

-- =========================================================================
-- 5. COMMANDS AND KEYMAPS
-- =========================================================================

-- :ClearProjects: wipe the legacy project.nvim history file, if one remains.
vim.api.nvim_create_user_command("ClearProjects", function()
  local history_file = vim.fn.stdpath("data") .. "/project_nvim/project_history"
  os.remove(history_file)
  print("Project history cleared. (Restart Neovim to reflect changes)")
end, { desc = "Wipe the recent projects list" })

-- :AsyncDelete [path]: delete a file or folder in the background.
vim.api.nvim_create_user_command("AsyncDelete", function(opts)
  local path = (opts.args ~= "") and vim.fn.expand(opts.args) or vim.api.nvim_buf_get_name(0)
  if not path or path == "" then
    vim.notify("No file or path specified to delete", vim.log.levels.WARN, { title = "Async Delete" })
    return
  end
  local name = vim.fn.fnamemodify(path, ":t")
  local is_dir = vim.fn.isdirectory(path) == 1
  local prompt_msg = string.format("Move %s '%s' to trash? [y/N]: ", is_dir and "folder" or "file", name)
  vim.ui.input({ prompt = prompt_msg }, function(choice)
    if choice and (choice:lower() == "y" or choice:lower() == "yes") then
      if _G.Async_Delete_Path then
        _G.Async_Delete_Path(path, function()
          if _G.Explorer_Refresh then _G.Explorer_Refresh() end
        end)
      end
    end
  end)
end, { nargs = "?", complete = "file", desc = "Delete file or directory asynchronously in background" })

-- :CleanDeletedBuffers: close unmodified buffers whose file no longer exists on disk.
vim.api.nvim_create_user_command("CleanDeletedBuffers", function()
  local closed = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted then
      local name = vim.api.nvim_buf_get_name(bufnr)
      local buftype = vim.bo[bufnr].buftype
      if buftype == "" and name ~= "" and vim.fn.filereadable(name) == 0 and not vim.bo[bufnr].modified then
        if _G.Safe_Delete_Buffer then
          _G.Safe_Delete_Buffer(bufnr, true)
        else
          pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
        closed = closed + 1
      end
    end
  end
  if closed > 0 then
    vim.notify(string.format("Closed %d buffer(s) for deleted files.", closed), vim.log.levels.INFO, { title = "Clean Buffers" })
  else
    vim.notify("No deleted file buffers found.", vim.log.levels.INFO, { title = "Clean Buffers" })
  end
end, { desc = "Close all unmodified buffers whose underlying file was deleted from disk" })

-- Search is literal by default: `/` and `?` are prefixed with `\V` (very nomagic). In Normal mode
-- `?` opens the shortcuts sheet instead (below); `/` then `N` still searches backward.
vim.keymap.set({ 'n', 'v' }, '/', '/\\V', { noremap = true, desc = "Literal Search Forward" })
vim.keymap.set('v', '?', '?\\V', { noremap = true, desc = "Literal Search Backward" })

-- Shortcuts sheet: `?` shows shortcuts.md from the config directory as a read-only tab in the code
-- pane, in any project. It is a scratch buffer, so it never changes the project root, is never
-- saved in a session, and cannot be written back to the file. It is reloaded from the file on
-- every open, so edits to shortcuts.md show up without a restart.
local shortcuts_buf
local shortcuts_from_dashboard = false

--- Report a blocked edit in the shortcuts sheet.
local function shortcuts_read_only()
  vim.notify("The shortcuts sheet is read-only.", vim.log.levels.WARN, { title = "Shortcuts" })
end

--- Close the shortcuts sheet like a file tab. Opened from the dashboard with no other file open,
--- it goes back to the dashboard instead of leaving an empty buffer.
local function close_shortcuts()
  if not (shortcuts_buf and vim.api.nvim_buf_is_valid(shortcuts_buf)) then return end
  _G.Close_File(shortcuts_buf)
  local buf = vim.api.nvim_get_current_buf()
  local empty = vim.api.nvim_buf_get_name(buf) == "" and vim.bo[buf].buftype == "" and not vim.bo[buf].modified
    and vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
  if shortcuts_from_dashboard and empty then
    vim.cmd("Alpha")
    pcall(vim.api.nvim_buf_delete, buf, {})
  end
end

--- Open the shortcuts sheet, or close it when it is the current buffer.
function _G.Toggle_Shortcuts()
  if shortcuts_buf and vim.api.nvim_get_current_buf() == shortcuts_buf then
    close_shortcuts()
    return
  end

  local path = vim.fn.stdpath("config") .. "/shortcuts.md"
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    vim.notify("Cannot read " .. path, vim.log.levels.ERROR, { title = "Shortcuts" })
    return
  end

  -- Closing the tab unloads the buffer (mini.bufremove), so start a fresh one after that.
  if shortcuts_buf and not vim.api.nvim_buf_is_loaded(shortcuts_buf) then
    pcall(vim.api.nvim_buf_delete, shortcuts_buf, { force = true })
    shortcuts_buf = nil
  end
  local buf = shortcuts_buf
  if not buf then
    buf = vim.api.nvim_create_buf(true, true)
    shortcuts_buf = buf
    vim.api.nvim_buf_set_name(buf, "shortcuts://Shortcuts.md")
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.b[buf].shortcuts_sheet = true -- keeps the scrollbar off (nvim-scrollbar's `exclude.when`)
    -- No line numbers: table rows that wrap in a narrow pane are drawn as virtual lines, which have
    -- none, so the column would have gaps. `[0]` limits this to the sheet, not the window's files.
    vim.api.nvim_create_autocmd("BufWinEnter", {
      buf = buf,
      callback = function()
        local wo = vim.wo[vim.api.nvim_get_current_win()][0]
        wo.number = false
        wo.relativenumber = false
      end,
    })

    local function map(modes, lhs, rhs)
      vim.keymap.set(modes, lhs, rhs, { buf = buf, silent = true, nowait = true, desc = "Shortcuts (read-only)" })
    end
    map("n", { "?", "q", "<leader>w" }, close_shortcuts)
    map({ "n", "i", "v" }, "<C-s>", shortcuts_read_only)
    -- 'nomodifiable' blocks every edit, but the custom cut/paste mappings would raise a Lua error
    -- for it, so replace them with a plain notice.
    map({ "x", "s" }, { "d", "x", "<C-x>", "p", "P", "<BS>", "<Del>" }, shortcuts_read_only)
  end
  shortcuts_from_dashboard = vim.bo.filetype == "alpha"

  vim.bo[buf].buflisted = true
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].readonly = true
  vim.bo[buf].modified = false
  if vim.bo[buf].filetype ~= "markdown" then vim.bo[buf].filetype = "markdown" end

  _G.Show_Buffer(buf)
end

vim.keymap.set('n', '?', function() _G.Toggle_Shortcuts() end, { noremap = true, silent = true, desc = "Shortcuts Sheet (Read-only)" })

-- fzf-lua file finders and grep
vim.keymap.set('n', '<C-f>', function() require('fzf-lua').blines() end, { noremap = true, silent = true, desc = "Fuzzy Find in File (fzf-lua)" })
vim.keymap.set('n', '<leader>f', function() if _G.Ensure_Code_Window then _G.Ensure_Code_Window() end; require('fzf-lua').files() end, { noremap = true, silent = true, desc = "Find Files (fzf-lua)" })
vim.keymap.set('n', '<leader>F', function() if _G.Ensure_Code_Window then _G.Ensure_Code_Window() end; require('fzf-lua').live_grep() end, { noremap = true, silent = true, desc = "Find Text (fzf-lua)" })
vim.keymap.set('n', { '<leader>d', '<leader>fd', '<leader>fb' }, function() _G.Fzf_Browse_Dirs() end, { noremap = true, silent = true, desc = "Browse Directories (Root)" })

-- =========================================================================
-- DEBUGGING KEYMAPS (DAP / Delve)
-- =========================================================================
vim.keymap.set('n', '<leader>dc', function() require('dap').continue() end, { noremap = true, silent = true, desc = "Debug: Start / Continue" })
vim.keymap.set('n', '<leader>db', function() require('dap').toggle_breakpoint() end, { noremap = true, silent = true, desc = "Debug: Toggle Breakpoint" })
vim.keymap.set('n', '<leader>dB', function()
  vim.ui.input({ prompt = "Breakpoint condition: " }, function(condition)
    if condition and condition ~= "" then
      require('dap').set_breakpoint(condition)
    end
  end)
end, { noremap = true, silent = true, desc = "Debug: Conditional Breakpoint" })
vim.keymap.set('n', '<leader>dn', function() require('dap').step_over() end, { noremap = true, silent = true, desc = "Debug: Step Over (Next)" })
vim.keymap.set('n', '<leader>di', function() require('dap').step_into() end, { noremap = true, silent = true, desc = "Debug: Step Into" })
vim.keymap.set('n', '<leader>do', function() require('dap').step_out() end, { noremap = true, silent = true, desc = "Debug: Step Out" })
vim.keymap.set('n', '<leader>dt', function()
  local ft = vim.bo.filetype
  if ft ~= "go" then
    vim.notify("Not a Go buffer", vim.log.levels.WARN)
    return
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(bufnr)
  local file_dir = vim.fs.dirname(file_path)
  local root = vim.fs.root(file_dir, { "go.mod", "go.work", ".git" }) or file_dir
  local rel_dir = "."
  if file_dir ~= root and file_dir:sub(1, #root) == root then
    rel_dir = "./" .. file_dir:sub(#root + 2):gsub("\\", "/")
  end
  -- Loading nvim-dap runs its config, which sets up dap-go.
  require("dap")
  local dap_go = require("dap-go")
  local ok = dap_go.debug_test({
    program = rel_dir,
    cwd = root,
  })
  if not ok then
    require("dap").run({
      type = "go",
      name = "Debug Test (Package)",
      request = "launch",
      mode = "test",
      program = rel_dir,
      cwd = root,
      outputMode = "remote",
    })
  end
end, { noremap = true, silent = true, desc = "Debug: Go Test Under Cursor" })
vim.keymap.set('n', '<leader>dT', function() require('dap'); require('dap-go').debug_last_test() end, { noremap = true, silent = true, desc = "Debug: Last Go Test" })
vim.keymap.set('n', '<leader>dq', function()
  require('dap').terminate()
  require('dapui').close()
end, { noremap = true, silent = true, desc = "Debug: Terminate & Close UI" })
vim.keymap.set('n', '<leader>du', function() require('dap'); require('dapui').toggle() end, { noremap = true, silent = true, desc = "Debug: Toggle DAP UI" })
vim.keymap.set('n', '<leader>dr', function() require('dap').repl.toggle() end, { noremap = true, silent = true, desc = "Debug: Toggle REPL" })
vim.keymap.set({ 'n', 'v' }, '<leader>de', function() require('dap'); require('dapui').eval() end, { noremap = true, silent = true, desc = "Debug: Evaluate Expression" })

-- =========================================================================
-- PROJECTS AND SESSIONS
-- =========================================================================
vim.keymap.set('n', '<leader>p', function() _G.Search_Sessions() end, { noremap = true, silent = true, desc = "Active Projects (Restore Tabs)" })
vim.keymap.set('n', '<leader>fp', function() _G.Open_Project_In_Tree() end, { noremap = true, silent = true, desc = "Find Recent Project Folders" })

-- Toggle the Aerial code outline sidebar.
vim.keymap.set("n", "<leader>a", function()
  -- From a sidebar, switch to the code window first.
  local ft = vim.bo.filetype
  if (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) or ft == "aerial" or ft == "terminals" or ft == "trouble" then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      local wft = vim.api.nvim_get_option_value("filetype", { buf = buf })
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" and not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(wft)) and wft ~= "aerial" and wft ~= "terminals" and wft ~= "trouble" and wft ~= "alpha" then
        vim.api.nvim_set_current_win(win)
        break
      end
    end
  end

  local aerial = require("aerial")
  if aerial.is_open() then
    aerial.close()
  else
    aerial.open({ focus = false })
    if _G.Fix_Sidebar_Widths then vim.schedule(_G.Fix_Sidebar_Widths) end
  end
end, { noremap = true, silent = true, desc = "Toggle Code Structure Sidebar" })

-- Toggle the file explorer sidebar (snacks.nvim).
vim.keymap.set("n", "<leader>e", function()
  -- With no active project (a file opened from the dashboard's Recent or Find), adopt the file's
  -- project first, so the tree roots there instead of wherever it was left.
  local file = vim.api.nvim_buf_get_name(0)
  if not _G._project_root and vim.bo.buftype == "" and vim.fn.filereadable(file) == 1 and _G.Open_Project_Directory then
    _G.Open_Project_Directory(vim.fs.root(file, ".git") or vim.fs.dirname(file))
  elseif _G.Explorer_Toggle then
    _G.Explorer_Toggle()
  end
  if _G.Fix_Sidebar_Widths then vim.schedule(_G.Fix_Sidebar_Widths) end
end, { noremap = true, silent = true, desc = "Toggle File Explorer" })

-- =========================================================================
-- HOME (RETURN TO DASHBOARD)
-- =========================================================================
vim.keymap.set('n', '<leader>h', function()
  if vim.bo.filetype == "alpha" then return end
  -- Save the session under the project's own root and close everything, then open the dashboard.
  _G.Close_Project()
  vim.cmd("Alpha")
end, { noremap = true, silent = true, desc = "Save & Return to Dashboard" })

-- Cycle focus between the file explorer, the code window, and Aerial (forward or reverse).
local function cycle_panel_focus(reverse)
  local current_ft = vim.bo.filetype
  local in_explorer = _G.Is_Explorer_Ft and _G.Is_Explorer_Ft(current_ft)

  -- Find the first normal (non-sidebar) code window.
  local function find_code_win()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" and not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) and ft ~= "aerial" and ft ~= "terminals" and ft ~= "trouble" and ft ~= "alpha" then
        return win
      end
    end
    return nil
  end

  -- Find the Aerial window, if it is open.
  local function find_aerial_win()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" and ft == "aerial" then
        return win
      end
    end
    return nil
  end

  local aerial_win = find_aerial_win()
  local code_win = find_code_win()

  if reverse then
    -- Reverse: Explorer -> Aerial -> Code -> Explorer.
    if in_explorer then
      if vim.api.nvim_get_mode().mode:match("^[iR]") then vim.cmd("stopinsert") end
      if aerial_win then
        vim.api.nvim_set_current_win(aerial_win)
      elseif code_win then
        vim.api.nvim_set_current_win(code_win)
      end
    elseif current_ft == "aerial" then
      if code_win then
        vim.api.nvim_set_current_win(code_win)
      else
        vim.cmd("wincmd p")
      end
    else
      if _G.Explorer_Focus then _G.Explorer_Focus() end
    end
  else
    -- Forward: Explorer -> Code -> Aerial -> Explorer.
    if in_explorer then
      if vim.api.nvim_get_mode().mode:match("^[iR]") then vim.cmd("stopinsert") end
      if code_win then
        vim.api.nvim_set_current_win(code_win)
      else
        vim.cmd("wincmd p")
      end
    elseif current_ft == "aerial" then
      if _G.Explorer_Focus then _G.Explorer_Focus() end
    else
      if aerial_win then
        vim.api.nvim_set_current_win(aerial_win)
      else
        if _G.Explorer_Focus then _G.Explorer_Focus() end
      end
    end
  end
end

-- Alt+e / Alt+Shift+e act as fallbacks for terminals that do not pass Ctrl+Alt+Shift.
vim.keymap.set({ 'n', 'i', 'v' }, { '<C-M-e>', '<M-e>' }, function() cycle_panel_focus(false) end, { noremap = true, silent = true, desc = "Cycle Focus Forward: File -> Structure -> Tree" })
vim.keymap.set({ 'n', 'i', 'v' }, { '<C-M-S-e>', '<C-A-S-e>', '<M-S-e>' }, function() cycle_panel_focus(true) end, { noremap = true, silent = true, desc = "Cycle Focus Reverse: File -> Tree -> Structure" })

--- Check whether a window is a code pane (not a sidebar, terminal, or float).
---@param win integer
---@return boolean
local function is_code_win(win)
  if vim.api.nvim_win_get_config(win).relative ~= "" then return false end
  local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
  return not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) and ft ~= "aerial" and ft ~= "terminals" and ft ~= "trouble" and ft ~= "alpha"
end

--- Find another pane in the current tab that shows the buffer.
---@param bufnr integer
---@return integer? win
local function shown_in_other_pane(bufnr)
  local cur = vim.api.nvim_get_current_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win ~= cur and vim.api.nvim_win_get_buf(win) == bufnr and is_code_win(win) then return win end
  end
end

--- Show a buffer: jump to the pane already showing it, otherwise open it in the focused code pane.
---@param bufnr integer
function _G.Show_Buffer(bufnr)
  local win = shown_in_other_pane(bufnr)
  if win then return vim.api.nvim_set_current_win(win) end
  if not is_code_win(0) and _G.Ensure_Code_Window then _G.Ensure_Code_Window() end
  vim.api.nvim_set_current_buf(bufnr)
end

--- Cycle files in the focused pane in tab-bar order, skipping files already shown in another split,
--- so two panes never end up showing the same file.
---@param step integer 1 for the next file, -1 for the previous
local function cycle_buffers(step)
  local cur = vim.api.nvim_get_current_buf()
  local function index_of(list)
    for i, id in ipairs(list) do
      if id == cur then return i end
    end
  end

  local ok, bufferline = pcall(require, "bufferline")
  local order = ok and vim.tbl_map(function(e) return e.id end, bufferline.get_elements().elements) or {}
  local idx = index_of(order)
  -- If the tab bar is not drawn yet or lacks the current buffer, fall back to buffer-number order.
  if not idx then
    order = vim.tbl_map(function(b) return b.bufnr end, vim.fn.getbufinfo({ buflisted = 1 }))
    idx = index_of(order)
  end
  if not idx then
    pcall(vim.cmd, step > 0 and "bnext" or "bprevious")
    return
  end

  for i = 1, #order - 1 do
    local id = order[(idx - 1 + step * i) % #order + 1]
    if not shown_in_other_pane(id) then
      vim.api.nvim_set_current_buf(id)
      return
    end
  end
end

vim.keymap.set('n', '<Tab>', function() cycle_buffers(1) end, { noremap = true, silent = true, desc = "Next File Tab" })
vim.keymap.set('n', '<S-Tab>', function() cycle_buffers(-1) end, { noremap = true, silent = true, desc = "Previous File Tab" })

-- Window navigation (Ctrl+h/j/k/l moves between panes and sidebars).
vim.keymap.set('n', '<C-h>', '<C-w>h', { noremap = true, silent = true, desc = "Focus Pane Left" })
vim.keymap.set('n', '<C-j>', '<C-w>j', { noremap = true, silent = true, desc = "Focus Pane Below" })
vim.keymap.set('n', '<C-k>', '<C-w>k', { noremap = true, silent = true, desc = "Focus Pane Above" })
vim.keymap.set('n', '<C-l>', '<C-w>l', { noremap = true, silent = true, desc = "Focus Pane Right" })

-- Only the focused code pane shows the cursorline, so it is obvious which split has focus
-- (sidebars keep theirs: it marks the selected node or symbol).
local function set_pane_cursorline(on)
  return function()
    if vim.bo.buftype ~= "" or not is_code_win(0) then return end
    vim.opt_local.cursorline = on
  end
end
local pane_focus_group = vim.api.nvim_create_augroup("PaneFocusCursorline", { clear = true })
vim.api.nvim_create_autocmd({ "WinEnter", "BufWinEnter" }, { group = pane_focus_group, callback = set_pane_cursorline(true) })
vim.api.nvim_create_autocmd("WinLeave", { group = pane_focus_group, callback = set_pane_cursorline(false) })

-- The explorer list is never typed into, so Insert mode there only blocks its keys. It stays on
-- when the tree is focused from Insert mode (Alt+e, a mouse click) or when a deferred startinsert
-- lands on it (closing the last terminal). Its filter input (`snacks_picker_input`) and
-- vim.ui.input prompts (create, rename, delete) have their own filetypes, so they keep Insert mode.
local tree_insert_group = vim.api.nvim_create_augroup("ExplorerNoInsert", { clear = true })
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "InsertEnter" }, {
  group = tree_insert_group,
  callback = function()
    if vim.bo.filetype ~= "snacks_picker_list" then return end
    -- Check once the mapping or click that moved focus has finished.
    vim.schedule(function()
      if vim.bo.filetype == "snacks_picker_list" and vim.api.nvim_get_mode().mode:match("^[iR]") then vim.cmd("stopinsert") end
    end)
  end,
})

-- Smart close
local function get_normal_window_count()
  local count = 0
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local config = vim.api.nvim_win_get_config(win)
    if config.relative == "" then
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
      if not (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(ft)) and ft ~= "terminals" and ft ~= "trouble" and ft ~= "aerial" and ft ~= "alpha" then
        count = count + 1
      end
    end
  end
  return count
end

--- Close a file like an editor tab: ask about unsaved changes, close the split panes showing it
--- (never the last code pane, which switches to another file instead), then drop it from the tab
--- bar.
---@param bufnr? integer Buffer to close (defaults to the current buffer)
function _G.Close_File(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end

  if vim.bo[bufnr].modified then
    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t")
    local choice = vim.fn.confirm(("Save changes to '%s'?"):format(name ~= "" and name or "[No Name]"), "&Save\n&Discard\n&Cancel", 1, "Question")
    if choice == 1 then
      pcall(vim.api.nvim_buf_call, bufnr, function() vim.cmd("write") end)
      -- The write failed (e.g. no file name): keep the file open.
      if vim.bo[bufnr].modified then return end
    elseif choice ~= 2 then
      return
    end
  end

  for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
    local tab_panes = vim.tbl_filter(is_code_win, vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(win)))
    if is_code_win(win) and #tab_panes > 1 then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  if _G.Safe_Delete_Buffer then
    _G.Safe_Delete_Buffer(bufnr, true)
  else
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
  end
end

vim.keymap.set('n', '<leader>w', function()
  if (_G.Is_Explorer_Ft and _G.Is_Explorer_Ft(vim.bo.filetype)) or vim.bo.filetype == "aerial" or vim.bo.filetype == "alpha" then return end
  -- Help, quickfix, and other special windows: just close the pane.
  if vim.bo.buftype ~= "" and get_normal_window_count() > 1 then
    vim.cmd("close")
    return
  end
  _G.Close_File(0)
end, { noremap = true, silent = true, desc = "Close File (and its Split)" })

-- Macros are off. blink.cmp turns completion, signature help and its keymaps off while a register
-- is being recorded or replayed, and with cmdheight=0 nothing shows "recording @k", so a stray `qk`
-- silently ended LSP suggestions (2026-12-14). `q` can no longer start a recording; it only stops
-- one that is already running, so a session is never stuck recording. `Q` and `@` replay nothing.
-- This also removes `q:`/`q/`/`q?` (command-line window) and `@:`. Buffer-local `q` mappings
-- (file explorer, image viewer, shortcuts sheet, plugin panels) take precedence and still close
-- their windows.
vim.keymap.set("n", "q", function() return vim.fn.reg_recording() ~= "" and "q" or "" end,
  { expr = true, desc = "Macros disabled (q only stops a running recording)" })
vim.keymap.set({ "n", "x" }, { "Q", "@" }, "<Nop>", { desc = "Macros disabled" })

-- General core bindings
vim.keymap.set('n', '<leader>q', function()
  local is_dashboard = vim.bo.filetype == "alpha"
  if not is_dashboard then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) then
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.api.nvim_get_option_value("filetype", { buf = buf }) == "alpha" then
          is_dashboard = true
          break
        end
      end
    end
  end

  if is_dashboard then
    vim.cmd("qa")
  else
    vim.notify("Quitting Neovim is only allowed from the dashboard. Use <leader>h to return to dashboard.", vim.log.levels.WARN, { title = "Quit NVIM" })
  end
end, { noremap = true, silent = true, desc = "Quit NVIM (Dashboard Only)" })
vim.keymap.set({ 'n', 'i', 'v' }, '<C-s>', '<cmd>w<CR>', { noremap = true, silent = true })
-- Undo and redo. Ctrl+z undoes instead of suspending Neovim.
vim.keymap.set('n', '<C-z>', 'u', { noremap = true, silent = true, desc = "Undo" })
vim.keymap.set('i', '<C-z>', '<C-g>u<C-o>u', { noremap = true, silent = true, desc = "Undo (Insert)" })
vim.keymap.set({ 'v', 'x', 's' }, '<C-z>', '<Esc>u', { noremap = true, silent = true, desc = "Undo" })
vim.keymap.set({ 'c', 't' }, '<C-z>', '<Nop>', { noremap = true, silent = true, desc = "Disabled Ctrl-Z suspension" })

vim.keymap.set('n', '<C-y>', '<C-r>', { noremap = true, silent = true, desc = "Redo" })
vim.keymap.set('i', '<C-y>', '<C-o><C-r>', { noremap = true, silent = true, desc = "Redo (Insert)" })
vim.keymap.set({ 'v', 'x', 's' }, '<C-y>', '<Esc><C-r>', { noremap = true, silent = true, desc = "Redo" })
local multicursor_ns = vim.api.nvim_create_namespace("nvim.multicursor")

--- Smart escape: stop any active snippet, clear search highlights and multicursors, and return to
--- Normal mode.
local function smart_escape()
  if vim.snippet and vim.snippet.active() then
    pcall(vim.snippet.stop)
  end
  vim.api.nvim_buf_clear_namespace(0, multicursor_ns, 0, -1)
  vim.cmd("nohlsearch")
  local mode = vim.api.nvim_get_mode().mode
  if mode ~= "n" then
    vim.cmd("stopinsert")
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
  end
end

-- Stop snippet sessions on leaving Insert or Select mode, so placeholders cannot trap the cursor.
vim.api.nvim_create_autocmd("ModeChanged", {
  group = vim.api.nvim_create_augroup("SnippetAutoStop", { clear = true }),
  pattern = { "i:n", "s:n", "i:v", "s:v" },
  callback = function()
    if vim.snippet and vim.snippet.active() then
      pcall(vim.snippet.stop)
    end
  end,
})

vim.keymap.set('n', '<Esc>', smart_escape, { noremap = true, silent = true, desc = "Escape / Clear Search / Stop Snippet" })

-- Alt+u acts as Escape.
vim.keymap.set({ 'i', 'n', 'v', 'x', 's' }, { '<M-u>', '<M-U>', '<M-S-u>' }, smart_escape, { noremap = true, silent = true, desc = "Escape / Clear Search / Stop Snippet" })

-- On the command line (`:`, `/` and vim.ui.input prompts), Alt+u and Alt+j cancel. They cannot use
-- smart_escape: it feeds a non-typed <Esc>, and a non-typed <Esc> runs the command line instead of
-- quitting it (`:help c_<Esc>`). <C-c> always quits without running it.
vim.keymap.set('c', { '<M-u>', '<M-U>', '<M-S-u>', '<M-j>' }, '<C-c>', { noremap = true, silent = true, desc = "Cancel Command Line" })

-- Alt+b and Alt+Backspace both act as plain Backspace (terminals send Alt+BS as Esc+BS, which
-- would otherwise escape to Normal mode).
vim.keymap.set({ 'i', 'c' }, { '<M-b>', '<M-BS>' }, '<BS>', { noremap = true, silent = true, desc = "Backspace" })

-- Ctrl+Backspace deletes the previous word (Insert mode and the command line). <C-g>u makes it its
-- own undo step. Needs a terminal that speaks the kitty keyboard protocol (kitty, WezTerm).
-- Ghostty sends ^W for it instead (~/.config/ghostty/config), which nvim's own Insert-mode <C-w>
-- (<C-g>u<C-w>) and the command line treat the same way. Other terminals send <C-h>, which is
-- Home in Insert mode (below).
vim.keymap.set('i', '<C-BS>', '<C-g>u<C-w>', { noremap = true, silent = true, desc = "Delete Previous Word (Insert)" })
vim.keymap.set('c', '<C-BS>', '<C-w>', { noremap = true, silent = true, desc = "Delete Previous Word (Cmdline)" })

-- Alt+o: run one Normal-mode command from Insert mode.
vim.keymap.set('i', { '<M-o>', '<M-O>', '<M-S-o>' }, '<C-o>', { noremap = true, silent = true, desc = "Execute single Normal command from Insert" })

-- Alt+h/j/k/l: directional movement.
-- Insert mode: step by character or line.
vim.keymap.set('i', '<M-h>', '<Left>',  { noremap = true, silent = true, desc = "Move Left (Insert)" })
vim.keymap.set('i', '<M-j>', '<Down>',  { noremap = true, silent = true, desc = "Move Down (Insert)" })
vim.keymap.set('i', '<M-k>', '<Up>',    { noremap = true, silent = true, desc = "Move Up (Insert)" })
vim.keymap.set('i', '<M-l>', '<Right>', { noremap = true, silent = true, desc = "Move Right (Insert)" })
-- Command line: Alt+h / Alt+l step by character (Alt+j cancels, see above).
vim.keymap.set('c', '<M-h>', '<Left>',  { noremap = true, silent = true, desc = "Move Left (Cmdline)" })
vim.keymap.set('c', '<M-l>', '<Right>', { noremap = true, silent = true, desc = "Move Right (Cmdline)" })

-- Normal mode: directional movement.
vim.keymap.set('n', '<M-h>', 'h', { noremap = true, silent = true, desc = "Move Left (Normal)" })
vim.keymap.set('n', '<M-j>', 'j', { noremap = true, silent = true, desc = "Move Down (Normal)" })
vim.keymap.set('n', '<M-k>', 'k', { noremap = true, silent = true, desc = "Move Up (Normal)" })
vim.keymap.set('n', '<M-l>', 'l', { noremap = true, silent = true, desc = "Move Right (Normal)" })

--- Cancel the selection and move, returning to Insert mode if the selection began there.
---@param dir string Direction key to move with (e.g. "l")
local function cancel_visual_and_move(dir)
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false

  local esc = vim.api.nvim_replace_termcodes('<Esc>', true, false, true)
  vim.api.nvim_feedkeys(esc, 'x', false)

  if from_insert then
    if dir == 'l' then
      local line = vim.api.nvim_get_current_line()
      local col = vim.api.nvim_win_get_cursor(0)[2]
      if col >= #line - 1 then
        vim.cmd('startinsert!')
      else
        pcall(vim.cmd, 'normal! l')
        vim.cmd('startinsert')
      end
    else
      pcall(vim.cmd, 'normal! ' .. dir)
      vim.cmd('startinsert')
    end
  else
    pcall(vim.cmd, 'normal! ' .. dir)
  end
end

for _, key in ipairs({ 'h', 'j', 'k', 'l' }) do
  local dir_names = { h = "Left", j = "Down", k = "Up", l = "Right" }
  vim.keymap.set({ 'v', 'x', 's' }, '<M-' .. key .. '>', function()
    cancel_visual_and_move(key)
  end, { noremap = true, silent = true, desc = "Cancel Selection & Move " .. dir_names[key] })
end

-- Alt+Shift+h / Alt+Shift+l: jump to line start (first non-blank, then column 0) or line end.
local function jump_to_line_start_insert()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_get_current_line()
  local first_non_blank = line:find("%S")
  local target_col = first_non_blank and (first_non_blank - 1) or 0
  -- Already at or before the first non-blank character: go to column 0 instead.
  if col == target_col then
    vim.api.nvim_win_set_cursor(0, { row, 0 })
  else
    vim.api.nvim_win_set_cursor(0, { row, target_col })
  end
end

local function jump_to_line_end_insert()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_get_current_line()
  vim.api.nvim_win_set_cursor(0, { row, #line })
end

-- Insert mode jumps (stay in Insert mode).
vim.keymap.set('i', { '<M-S-h>', '<M-H>' }, jump_to_line_start_insert, { noremap = true, silent = true, desc = "Go to First Character / Line Start (Insert)" })
vim.keymap.set('i', { '<M-S-l>', '<M-L>' }, jump_to_line_end_insert,   { noremap = true, silent = true, desc = "Go to Line End (Insert)" })

-- Command line jumps.
vim.keymap.set('c', { '<M-S-h>', '<M-H>' }, '<Home>', { noremap = true, silent = true, desc = "Go to Line Start (Cmdline)" })
vim.keymap.set('c', { '<M-S-l>', '<M-L>' }, '<End>',  { noremap = true, silent = true, desc = "Go to Line End (Cmdline)" })

-- Normal mode jumps.
vim.keymap.set('n', { '<M-S-h>', '<M-H>' }, '^', { noremap = true, silent = true, desc = "Go to First Non-Blank Character" })
vim.keymap.set('n', { '<M-S-l>', '<M-L>' }, '$', { noremap = true, silent = true, desc = "Go to Line End" })

-- Visual / Select mode jumps.
vim.keymap.set({ 'v', 'x' }, { '<M-S-h>', '<M-H>' }, '^', { noremap = true, silent = true, desc = "Extend Selection to First Non-Blank Character" })
vim.keymap.set({ 'v', 'x' }, { '<M-S-l>', '<M-L>' }, '$', { noremap = true, silent = true, desc = "Extend Selection to Line End" })

-- Ctrl+h / Ctrl+l: Home / End fallbacks in Insert mode.
vim.keymap.set('i', '<C-h>', '<Home>', { noremap = true, silent = true, desc = "Go to Line Start (Insert)" })
vim.keymap.set('i', '<C-l>', '<End>',  { noremap = true, silent = true, desc = "Go to Line End (Insert)" })

-- Word navigation (Alt+w / Alt+Shift+w).
-- Forward word: Alt+w.
vim.keymap.set('i', '<M-w>', '<C-o>w', { noremap = true, silent = true, desc = "Move Forward Word (Insert)" })
vim.keymap.set({ 'n', 'v', 'x' }, '<M-w>', 'w', { noremap = true, silent = true, desc = "Move Forward Word" })
vim.keymap.set('c', '<M-w>', '<S-Right>', { noremap = true, silent = true, desc = "Move Forward Word (Cmdline)" })

-- Backward word: Alt+Shift+w (or Alt+W).
vim.keymap.set('i', { '<M-S-w>', '<M-W>' }, '<C-o>b', { noremap = true, silent = true, desc = "Move Backward Word (Insert)" })
vim.keymap.set({ 'n', 'v', 'x' }, { '<M-S-w>', '<M-W>' }, 'b', { noremap = true, silent = true, desc = "Move Backward Word" })
vim.keymap.set('c', { '<M-S-w>', '<M-W>' }, '<S-Left>', { noremap = true, silent = true, desc = "Move Backward Word (Cmdline)" })

--- Open a path or URL with the OS default viewer and show any error returned by vim.ui.open().
---@param path string
local function open_external(path)
  local _, err = vim.ui.open(path)
  if err then vim.notify("Could not open " .. path .. ": " .. err, vim.log.levels.ERROR) end
end

-- Open the current file in the OS default viewer.
vim.keymap.set('n', '<leader>o', function()
  local path = ""
  if _G.Is_Explorer_Ft and _G.Is_Explorer_Ft(vim.bo.filetype) then
    local picker = _G.Explorer_Get and _G.Explorer_Get()
    local item = picker and picker:current()
    if item and item.file then
      path = item.dir and item.file or vim.fn.fnamemodify(item.file, ":h")
    end
    if path == "" then path = (picker and picker:cwd()) or vim.fn.getcwd() end
  else path = vim.fn.expand('%:p') end
  if path == "" then return end
  open_external(path)
end, { noremap = true, silent = true, desc = "Open in OS Explorer" })

-- Binary file handling (BinaryGuard): known binary extensions, plus unknown binaries detected by a
-- NUL-byte sniff.

-- Binary formats an OS viewer can open.
local external_exts = {
  "mp4", "mkv", "avi", "mov", "webm", "mp3", "flac", "wav",
  "zip", "tar", "gz", "bz2", "xz", "zst", "7z", "rar", "iso", "whl",
  "xlsx", "pptx",
}
-- Tabular and data binaries: show a text preview instead.
local data_exts = { "parquet", "feather", "arrow", "orc", "avro", "npy", "npz", "pkl", "pickle", "h5", "hdf5", "sqlite", "db" }
-- Opaque binaries: refuse to load.
local opaque_exts = { "pt", "pth", "onnx", "safetensors", "so", "o", "a", "exe", "dll", "bin", "class", "pyc" }

local function ext_set(list) local s = {} for _, e in ipairs(list) do s[e] = true end return s end
local ext_external, ext_data, ext_opaque = ext_set(external_exts), ext_set(data_exts), ext_set(opaque_exts)

local function is_binary_content(path)
  local f = io.open(path, "rb")
  if not f then return false end
  local chunk = f:read(8192) or ""
  f:close()
  return chunk:find("\0", 1, true) ~= nil
end

--- Build the preview command for a tabular/data binary file, or nil if no tool is installed.
---@param path string
---@return string[]?
local function data_preview_cmd(path)
  local ext = path:match("%.([^./]+)$"):lower()
  local py_by_ext = {
    parquet = "import pyarrow.parquet as pq,sys; f=pq.ParquetFile(sys.argv[1]); print(f.schema_arrow); print('rows:', f.metadata.num_rows, ' row_groups:', f.num_row_groups); print(); print(f.read_row_group(0).slice(0,100).to_pandas().to_string())",
    feather = "import pyarrow.feather as ft,sys; t=ft.read_table(sys.argv[1]); print(t.schema); print('rows:', t.num_rows); print(t.slice(0,100).to_pandas().to_string())",
    npy = "import numpy as np,sys; a=np.load(sys.argv[1], mmap_mode='r'); print(a.dtype, a.shape); print(a[:100])",
  }
  if ext == "parquet" and vim.fn.executable("duckdb") == 1 then
    local q = ("DESCRIBE SELECT * FROM '%s'; SELECT count(*) AS total_rows FROM '%s'; SELECT * FROM '%s' LIMIT 100;"):format(path, path, path)
    return { "duckdb", "-c", q }
  elseif ext == "parquet" and vim.fn.executable("pqrs") == 1 then
    return { "pqrs", "head", "--records", "100", path }
  elseif ext == "parquet" and vim.fn.executable("parquet-tools") == 1 then
    return { "parquet-tools", "show", "--n", "100", path }
  elseif py_by_ext[ext] and vim.fn.executable("python3") == 1 then
    return { "python3", "-c", py_by_ext[ext], path }
  elseif (ext == "sqlite" or ext == "db") and vim.fn.executable("sqlite3") == 1 then
    return { "sqlite3", path, ".schema" }
  end
  return nil
end

--- Populate a scratch preview buffer with text (string or line list), keeping trailing-newline
--- lines identical to vim.split(s, "\n", { trimempty = false }).
---@param buf integer
---@param path string
---@param content string|string[]
local function show_preview(buf, path, content)
  vim.schedule(function()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].swapfile = false
    vim.bo[buf].bufhidden = "wipe"
    local preview_name = "[preview] " .. vim.fn.fnamemodify(path, ":t")
    if vim.api.nvim_buf_get_name(buf) ~= preview_name then
      pcall(vim.api.nvim_buf_set_name, buf, preview_name)
    end
    vim.bo[buf].modifiable = true
    local lines = type(content) == "string" and (vim.endswith(content, "\n") and (content .. "\n") or content) or content
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.bo[buf].modified = false
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.api.nvim_win_is_valid(win) then vim.wo[win].wrap = false end
    end
  end)
end

local preview_tasks = {} ---@type table<integer, vim.async.Task>

local function reject_binary(buf, path, msg)
  vim.notify(msg .. ": " .. vim.fn.fnamemodify(path, ":t"), vim.log.levels.WARN)
  vim.schedule(function()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    -- Move every window off this buffer onto another open buffer first (falling back to a scratch
    -- buffer): with a sidebar open, the replacement that a raw force-delete picks can be an empty
    -- buffer and shift focus onto the explorer instead of another open file.
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.api.nvim_win_is_valid(win) then
        -- Trust the alternate buffer only if it is loaded (see the matching comment in
        -- safe_delete_buffer for why an unloaded one is unsafe here).
        local altnr = vim.api.nvim_win_call(win, function() return vim.fn.bufnr("#") end)
        if altnr > 0 and altnr ~= buf and vim.fn.bufloaded(altnr) == 1 then
          pcall(vim.fn.win_execute, win, "silent! keepalt buffer " .. altnr)
        end
        if vim.api.nvim_win_get_buf(win) == buf then
          local best, best_lastused = nil, -1
          for _, info in ipairs(vim.fn.getbufinfo({ buflisted = 1 })) do
            if info.bufnr ~= buf and info.loaded == 1 and info.lastused > best_lastused then
              best, best_lastused = info.bufnr, info.lastused
            end
          end
          if best then
            pcall(vim.api.nvim_win_set_buf, win, best)
          else
            local scratch = vim.api.nvim_create_buf(true, false)
            pcall(vim.api.nvim_win_set_buf, win, scratch)
          end
        end
      end
    end
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end

local binary_group = vim.api.nvim_create_augroup("BinaryGuard", { clear = true })

--- Preview a data binary asynchronously via vim.async, cancelling any superseded or wiped run.
---@param buf integer
---@param path string
local function preview_data_file(buf, path)
  local cmd = data_preview_cmd(path)
  if not cmd then
    reject_binary(buf, path, "Binary data file, no preview tool found (install duckdb or pyarrow)")
    return
  end
  if preview_tasks[buf] then preview_tasks[buf]:close() end
  local name = vim.fn.fnamemodify(path, ":t")
  show_preview(buf, path, "Loading preview for " .. name .. "...")
  local progress = Tool_Progress.start({ client = cmd[1], title = "Previewing", message = name })
  local finished = false
  local task
  task = vim.async.run(function()
    local ok, res = vim.async.pawait(3, vim.system, cmd, { text = true })
    vim.async.await(vim.schedule)
    if preview_tasks[buf] ~= task then return end
    finished = true
    preview_tasks[buf] = nil
    if not vim.api.nvim_buf_is_valid(buf) then
      progress:cancel()
      return
    end
    if not ok or res.code ~= 0 or not res.stdout or res.stdout == "" then
      progress:fail({ title = "Preview failed: " .. name })
      reject_binary(buf, path, "Binary data file, no preview tool found (install duckdb or pyarrow)")
      return
    end
    progress:finish({ title = "Previewed " .. name })
    show_preview(buf, path, res.stdout)
  end)
  preview_tasks[buf] = task
  task:on_complete(function()
    if preview_tasks[buf] == task then preview_tasks[buf] = nil end
    if not finished then vim.schedule(function() progress:cancel() end) end
  end)
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = binary_group,
    buf = buf,
    once = true,
    callback = function()
      if preview_tasks[buf] == task then task:close() end
    end,
  })
end

--- Reader for known binary extensions. BufReadCmd replaces the reader, so the file is never read
--- into memory.
---@param args table Autocmd callback arguments
local function known_binary_reader(args)
  local path = vim.fn.fnamemodify(args.match, ":p")
  local ext = (path:match("%.([^./]+)$") or ""):lower()
  if ext_external[ext] then
    open_external(path)
    reject_binary(args.buf, path, "Opened externally")
  elseif ext_data[ext] then
    preview_data_file(args.buf, path)
  else
    reject_binary(args.buf, path, "Binary file not opened")
  end
end

local known_patterns = {}
for _, list in ipairs({ external_exts, data_exts, opaque_exts }) do
  for _, e in ipairs(list) do table.insert(known_patterns, "*." .. e) end
end
vim.api.nvim_create_autocmd("BufReadCmd", { group = binary_group, pattern = known_patterns, callback = known_binary_reader })

--- Reader for .docx files. Neovim cannot render Word natively, so offer to convert to PDF
--- (LibreOffice) for in-buffer preview via pdfpreview.nvim, falling back to the OS viewer, or doing
--- nothing.
---@param args table Autocmd callback arguments
local function docx_reader(args)
  local path = vim.fn.fnamemodify(args.match, ":p")
  local name = vim.fn.fnamemodify(path, ":t")
  local soffice = vim.fn.executable("soffice") == 1 and "soffice"
    or (vim.fn.executable("libreoffice") == 1 and "libreoffice" or nil)

  local function ask_open_externally()
    local choice = vim.fn.confirm(("Open '%s' in the system viewer?"):format(name), "&Yes\n&No", 2, "Question")
    if choice == 1 then
      open_external(path)
      reject_binary(args.buf, path, "Opened externally")
    else
      reject_binary(args.buf, path, "Not opened")
    end
  end

  if not soffice then
    vim.notify("libreoffice/soffice not found: can't convert " .. name .. " to PDF", vim.log.levels.WARN)
    return ask_open_externally()
  end

  local choice = vim.fn.confirm(("Convert '%s' to PDF to view in nvim?"):format(name), "&Yes\n&No", 1, "Question")
  if choice ~= 1 then return ask_open_externally() end

  local pdf_path = vim.fn.fnamemodify(path, ":r") .. ".pdf"
  show_preview(args.buf, path, { "Converting " .. name .. " to PDF..." })
  local progress = Tool_Progress.start({ client = "libreoffice", title = "Converting to PDF", message = name })
  -- LibreOffice overwrites an existing output file of the same name without prompting.
  vim.system(
    { soffice, "--headless", "--convert-to", "pdf", "--outdir", vim.fn.fnamemodify(path, ":h"), path },
    { text = true },
    function(res)
      vim.schedule(function()
        if res.code ~= 0 or vim.fn.filereadable(pdf_path) == 0 then
          progress:fail({ title = "PDF conversion failed: " .. name })
          vim.notify("PDF conversion failed: " .. vim.trim(res.stderr or ""), vim.log.levels.ERROR)
          return reject_binary(args.buf, path, "Conversion failed")
        end
        progress:finish({ title = "Converted " .. name .. " to PDF" })
        -- show_preview already marked the placeholder bufhidden=wipe, so it is dropped once the
        -- window navigates away. keepalt avoids adding another alternate-buffer hop on top of the
        -- one left behind by show_preview's rename (renaming a buffer leaves an unlisted stub for
        -- its old name, see :help :file). This triggers pdfpreview.nvim's own BufReadCmd.
        vim.cmd("keepalt edit " .. vim.fn.fnameescape(pdf_path))
      end)
    end
  )
end
vim.api.nvim_create_autocmd("BufReadCmd", { group = binary_group, pattern = "*.docx", callback = docx_reader })

-- Unknown extensions: check the first 8 KB for NUL bytes. This also applies the large-file guard to
-- text files.
local LARGE_FILE_BYTES = 2 * 1024 * 1024
-- Image viewer and local Markdown inline images on top of Neovim 0.13's `vim.ui.img`
-- (lua/vim_img.lua). Loads lazily on the first image file or Markdown buffer.
local img_patterns = { "*.png", "*.jpg", "*.jpeg", "*.gif", "*.webp", "*.avif", "*.bmp", "*.tiff", "*.ico", "*.svg" }
local img_viewer_group = vim.api.nvim_create_augroup("VimImgViewer", { clear = true })
vim.api.nvim_create_autocmd("BufReadCmd", {
  group = img_viewer_group,
  pattern = img_patterns,
  callback = function(args)
    require("vim_img").open_image_buffer(args.buf, vim.fn.fnamemodify(args.match, ":p"))
  end,
})
vim.api.nvim_create_autocmd({ "BufWinEnter", "BufWritePost", "InsertLeave" }, {
  group = img_viewer_group,
  pattern = "*.md",
  callback = function(args)
    if vim.bo[args.buf].filetype == "markdown" then
      require("vim_img").refresh_markdown(args.buf)
    end
  end,
})

-- Image formats that lua/vim_img.lua renders. Their headers contain NUL bytes, so the binary sniff
-- below must skip them before the viewer displays them.
local ext_image = ext_set({ "png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "tiff", "ico", "svg" })
-- Known plain-text source/config extensions skip the synchronous 8 KB NUL-byte read on open
-- while still passing through the LARGE_FILE_BYTES size check below.
local ext_known_text = ext_set({
  "rs", "go", "mod", "sum", "work", "py", "pyi", "java", "kt", "kts", "gradle",
  "js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts", "json", "jsonc", "json5",
  "html", "htm", "css", "scss", "sass", "less", "xml", "yaml", "yml", "toml", "ini", "cfg", "conf",
  "lua", "vim", "sh", "bash", "zsh", "fish", "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "cu", "cuh",
  "md", "markdown", "txt", "csv", "tsv", "sql", "tex", "bib", "sty", "cls",
  "lock", "env", "gitignore", "gitattributes", "editorconfig", "dockerignore", "dockerfile",
  "makefile", "cmake", "proto", "graphql", "gql", "vue", "svelte", "astro",
})
vim.api.nvim_create_autocmd("BufReadPre", {
  group = binary_group,
  callback = function(args)
    local path = vim.fn.fnamemodify(args.match, ":p")
    -- pdfpreview.nvim handles PDFs with its own BufReadCmd.
    if path:match("%.pdf$") or path:match("%.PDF$") then return end
    -- lua/vim_img.lua renders image formats itself.
    local ext = (path:match("%.([^./]+)$") or ""):lower()
    if ext_image[ext] then return end
    local stat = vim.uv.fs_stat(path)
    if not stat or stat.type ~= "file" then return end
    if not ext_known_text[ext] and is_binary_content(path) then
      return reject_binary(args.buf, path, "Binary file not opened")
    end
    if stat.size > LARGE_FILE_BYTES then
      vim.b[args.buf].large_file = true
      vim.opt_local.swapfile = false
      vim.opt_local.undolevels = -1
      vim.opt_local.foldmethod = "manual"
      vim.opt_local.synmaxcol = 200
      vim.notify(("Large file (%.1f MB): syntax/treesitter/LSP disabled"):format(stat.size / 1048576), vim.log.levels.INFO)
    end
  end,
})

-- Run after filetype detection, so it can override plugin defaults.
vim.api.nvim_create_autocmd("FileType", {
  group = binary_group,
  callback = function(args)
    if not vim.b[args.buf].large_file then return end
    vim.cmd("syntax clear")
    vim.opt_local.syntax = "off"
    pcall(vim.treesitter.stop, args.buf)
    vim.opt_local.wrap = false
    vim.opt_local.relativenumber = false
  end,
})

-- <leader>G: open the git remote in the browser.
vim.keymap.set('n', '<leader>G', function()
  vim.system({ "git", "config", "--get", "remote.origin.url" }, { text = true }, function(res)
    local url = vim.trim(res.stdout or "")
    if res.code ~= 0 or url == "" then return end
    url = url:gsub("^git@([^:]+):", "https://%1/"):gsub("%.git$", "")
    vim.schedule(function() open_external(url) end)
  end)
end, { noremap = true, silent = true, desc = "Open Git Remote" })

-- Terminal buffers: no editor chrome, large scrollback, and mouse select-to-copy.
-- The global selectmode=mouse turns a drag into Select mode, which is useless in a terminal
-- buffer, so selectmode is cleared while a terminal buffer is focused and restored afterwards.
local term_group = vim.api.nvim_create_augroup("NativeTerminal", { clear = true })
local saved_selectmode
local function term_enter()
  if vim.bo.buftype ~= "terminal" then return end
  if not saved_selectmode then saved_selectmode = vim.o.selectmode end
  vim.o.selectmode = ""
end
local function term_leave()
  if saved_selectmode then
    vim.o.selectmode = saved_selectmode
    saved_selectmode = nil
  end
end
--- Return to Terminal mode, unless the view is scrolled back.
local function term_resume()
  if vim.bo.buftype == "terminal" and vim.fn.line("w$") == vim.fn.line("$") then vim.cmd.startinsert() end
end
vim.api.nvim_create_autocmd("TermOpen", {
  group = term_group,
  callback = function(args)
    local wo = vim.wo[vim.fn.bufwinid(args.buf)] or vim.wo
    wo.number = false
    wo.relativenumber = false
    wo.signcolumn = "no"
    wo.list = false
    wo.cursorline = false
    wo.scrolloff = 0
    vim.bo[args.buf].scrollback = 10000 -- 100000 made heavy output about 2.6 times slower
    -- Neovim leaves Terminal mode on every click the program does not read itself, and typed keys
    -- are then Normal-mode commands. So each mouse action goes back to the prompt when the button
    -- is released, except while the view is scrolled back.
    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buf = args.buf, silent = true, desc = desc })
    end
    -- Copy-on-select. A drag of one cell is a click that slipped, so it leaves the clipboard alone.
    local function copy_drag()
      local from, to = vim.fn.getpos("v"), vim.fn.getpos(".")
      local slip = from[2] == to[2] and math.abs(from[3] - to[3]) <= 1
      vim.cmd.normal({ slip and vim.keycode("<Esc>") or '"+y', bang = true })
      term_resume()
    end
    local function copy_words() vim.cmd.normal({ '"+y', bang = true }); term_resume() end
    map("x", "<LeftRelease>", copy_drag, "Copy selection")
    map("x", { "<2-LeftRelease>", "<3-LeftRelease>" }, copy_words, "Copy word or line")
    map("x", "<RightMouse>", '"+y', "Copy selection")
    map("n", "<RightMouse>", '"+p', "Paste")
    map("n", { "<LeftRelease>", "<RightRelease>", "<MiddleRelease>" }, term_resume, "Back to the prompt")
    map("n", "<ScrollWheelDown>", function()
      vim.cmd.normal({ vim.keycode("<ScrollWheelDown>"), bang = true })
      term_resume()
    end, "Scroll down, back to the prompt at the end")
    term_enter()
  end,
})
-- Scrolling down at the very end leaves Terminal mode too, so go straight back in that case.
local wheel_down, last_key = vim.keycode("<ScrollWheelDown>"), nil
vim.on_key(function(key) last_key = key end, vim.api.nvim_create_namespace("TermWheel"))
vim.api.nvim_create_autocmd("ModeChanged", {
  group = term_group,
  pattern = "t:nt",
  callback = function() if last_key == wheel_down then vim.schedule(term_resume) end end,
})
vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TermEnter" }, { group = term_group, callback = term_enter })
vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { group = term_group, callback = term_leave })

-- Screen dump, Ctrl+Alt+Shift+J. The Ghostty binding writes its screen to /tmp/<id>/screen.txt and
-- types <C-M-S-j>, the file's path, then <C-M-S-k> (see ~/.config/ghostty/config). Ghostty's screen
-- is nvim's whole UI, so in a terminal buffer this opens that terminal's own scrollback instead. In
-- any other buffer it opens Ghostty's file. ~/.zshrc handles the same keys at a plain prompt.

--- Read the path Ghostty types after <C-M-S-j>, up to <C-M-S-k>. Gives up after a second.
---@return string?
local function read_dump_path()
  local stop = vim.fn.keytrans(vim.keycode("<C-M-S-k>"))
  local chars, deadline = {}, vim.uv.hrtime() + 1e9
  while vim.uv.hrtime() < deadline do
    local c = vim.fn.getcharstr(0)
    if c == "" then
      vim.wait(5)
    elseif vim.fn.keytrans(c) == stop then
      return table.concat(chars)
    else
      chars[#chars + 1] = c
    end
  end
end

--- Write a terminal buffer's scrollback and screen to /tmp/nvim-term-<id>/screen.txt and open it.
local function dump_terminal(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, line in ipairs(lines) do lines[i] = line:gsub("%s+$", "") end
  while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
  local tmp = vim.env.TMPDIR or "/tmp"
  local dir = vim.uv.fs_mkdtemp(tmp .. "/nvim-term-XXXXXX")
  if not dir then
    vim.notify("Screen dump: could not create a directory in " .. tmp, vim.log.levels.ERROR)
    return
  end
  local path = dir .. "/screen.txt"
  if vim.fn.writefile(lines, path) ~= 0 then
    vim.notify("Screen dump: could not write " .. path, vim.log.levels.ERROR)
    return
  end
  open_external(path)
end

vim.keymap.set({ 'n', 'i', 'v', 'x', 's', 'c', 't' }, '<C-M-S-j>', function()
  local ghostty_dump = read_dump_path()
  if vim.bo.buftype == "terminal" then
    dump_terminal(0)
  elseif ghostty_dump and vim.uv.fs_stat(ghostty_dump) then
    open_external(ghostty_dump)
  end
end, { silent = true, desc = "Open screen dump (a terminal buffer's own scrollback)" })

-- Terminal mode: exit, shell history, and split shortcuts.
vim.keymap.set('t', '<Esc><Esc>', '<C-\\><C-n>', { noremap = true, silent = true })
-- Alt+k / Alt+j: step through shell history (send Up / Down to the running shell).
vim.keymap.set('t', '<M-k>', '<Up>',   { noremap = true, silent = true, desc = "Previous command (Terminal)" })
vim.keymap.set('t', '<M-j>', '<Down>', { noremap = true, silent = true, desc = "Next command (Terminal)" })
vim.keymap.set('n', '<leader>th', ':ToggleTerm direction=horizontal<CR>', { noremap = true, silent = true, desc = "Terminal (Horizontal)" })
vim.keymap.set('n', '<leader>tv', ':ToggleTerm direction=vertical size=40<CR>', { noremap = true, silent = true, desc = "Terminal (Vertical)" })

-- =========================================================================
-- SELECTION TRACKING AND VISUAL / SELECT MODE HANDLERS
-- =========================================================================
-- Whether the current selection started from Insert mode.
_G._selection_from_insert = false
local last_insert_exit = 0
local insert_selection_group = vim.api.nvim_create_augroup("InsertModeSelectionTracking", { clear = true })

vim.api.nvim_create_autocmd("ModeChanged", {
  group = insert_selection_group,
  pattern = "i:*",
  callback = function()
    last_insert_exit = vim.uv.hrtime()
  end,
})

vim.api.nvim_create_autocmd("ModeChanged", {
  group = insert_selection_group,
  pattern = "*:[vs\x16]*",
  callback = function()
    local diff_ms = (vim.uv.hrtime() - last_insert_exit) / 1e6
    if diff_ms < 150 then
      _G._selection_from_insert = true
    end
  end,
})

vim.api.nvim_create_autocmd("ModeChanged", {
  group = insert_selection_group,
  pattern = "[vs\x16]*:n",
  callback = function()
    vim.schedule(function()
      if vim.api.nvim_get_mode().mode == "n" then
        _G._selection_from_insert = false
      end
    end)
  end,
})

local function ensure_visual_mode()
  local mode = vim.api.nvim_get_mode().mode
  -- Select mode, charwise (s), linewise (S, e.g. a mouse triple-click) or blockwise (CTRL-S).
  if mode:find("^[sS\19]") then
    local cg = vim.api.nvim_replace_termcodes("<C-g>", true, false, true)
    vim.api.nvim_feedkeys(cg, "x", false)
  end
end

local function visual_yank()
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false
  ensure_visual_mode()
  local cur = vim.api.nvim_win_get_cursor(0)
  vim.cmd("normal! y")
  if from_insert then
    pcall(vim.api.nvim_win_set_cursor, 0, cur)
    vim.cmd("startinsert")
  end
end

local function visual_cut()
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false
  ensure_visual_mode()
  vim.cmd("normal! d")
  if from_insert then
    vim.cmd("startinsert")
  end
end

local function visual_delete_blackhole()
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false
  ensure_visual_mode()
  vim.cmd('normal! "_d')
  if from_insert then
    vim.cmd("startinsert")
  end
end

local function visual_paste()
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false
  ensure_visual_mode()
  vim.cmd('normal! "_dP')
  if from_insert then
    vim.cmd("startinsert")
  end
end

--- Alt+C: toggle comments on the selected lines, like Ctrl+/ in VS Code. It runs the built-in `gc`
--- operator, which takes the comment syntax from the 'commentstring' of the language under the
--- cursor. The lookup is treesitter-aware: a <script> block in HTML gets `//`, a Lua code fence in
--- Markdown gets `--`. A selection started from Insert mode returns there, with the cursor kept on
--- the same character although the comment marker shifted the line.
local function visual_toggle_comment()
  local from_insert = _G._selection_from_insert
  _G._selection_from_insert = false
  ensure_visual_mode()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local before = #vim.api.nvim_buf_get_lines(0, row - 1, row, true)[1]
  vim.api.nvim_feedkeys("gc", "mx", false) -- "m": run the built-in gc mapping
  if from_insert then
    local after = #(vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or "")
    pcall(vim.api.nvim_win_set_cursor, 0, { row, math.max(0, col + after - before) })
    vim.cmd("startinsert")
  end
end

local function start_selection_from_insert(motion)
  _G._selection_from_insert = true
  vim.cmd("stopinsert")
  vim.cmd("normal! v" .. motion)
end

-- Visual / Select mode overrides.
local visual_modes = { 'v', 'x', 's' }
vim.keymap.set(visual_modes, { '<BS>', '<Del>' }, visual_delete_blackhole, { noremap = true, silent = true, desc = "Delete selection" })
vim.keymap.set(visual_modes, { 'p', 'P' }, visual_paste, { noremap = true, silent = true, desc = "Paste over selection" })
vim.keymap.set(visual_modes, '<M-c>', visual_toggle_comment, { noremap = true, silent = true, desc = "Toggle comment on selection" })
-- Alt+C without a selection toggles the current line (a count covers that many lines: 3<M-c>).
vim.keymap.set('n', '<M-c>', 'gcc', { remap = true, silent = true, desc = "Toggle comment on line" })

-- Selection keys (Shift+H/J/K/L, Shift+W/B, Shift+Arrows)
-- Shift+H: select word backward.
vim.keymap.set('n', { 'H', '<S-h>', '<S-Left>' }, 'vb', { noremap = true, silent = true, desc = "Select word backward" })
vim.keymap.set({ 'v', 'x' }, { 'H', '<S-h>', '<S-Left>' }, 'b', { noremap = true, silent = true, desc = "Extend selection word backward" })

-- Shift+L: select word forward.
vim.keymap.set('n', { 'L', '<S-l>', '<S-Right>' }, 'vw', { noremap = true, silent = true, desc = "Select word forward" })
vim.keymap.set({ 'v', 'x' }, { 'L', '<S-l>', '<S-Right>' }, 'w', { noremap = true, silent = true, desc = "Extend selection word forward" })

-- Shift+J / Alt+Shift+J: select lines downward.
vim.keymap.set('n', { 'J', '<S-j>', '<S-Down>', '<M-S-j>', '<M-J>' }, 'vj', { noremap = true, silent = true, desc = "Select line downward" })
vim.keymap.set({ 'v', 'x' }, { 'J', '<S-j>', '<S-Down>', '<M-S-j>', '<M-J>' }, 'j', { noremap = true, silent = true, desc = "Extend selection downward" })

-- Shift+K / Alt+Shift+K: select lines upward.
vim.keymap.set('n', { 'K', '<S-k>', '<S-Up>', '<M-S-k>', '<M-K>' }, 'vk', { noremap = true, silent = true, desc = "Select line upward" })
vim.keymap.set({ 'v', 'x' }, { 'K', '<S-k>', '<S-Up>', '<M-S-k>', '<M-K>' }, 'k', { noremap = true, silent = true, desc = "Extend selection upward" })

-- Shift+W: select the next WORD (enters Visual mode and extends the selection).
vim.keymap.set('n', { 'W', '<S-w>' }, 'vW', { noremap = true, silent = true, desc = "Select forward WORD" })
vim.keymap.set({ 'v', 'x' }, { 'W', '<S-w>' }, 'W', { noremap = true, silent = true, desc = "Extend selection forward WORD" })

-- Shift+B: select the previous WORD (enters Visual mode and extends the selection).
vim.keymap.set('n', { 'B', '<S-b>' }, 'vB', { noremap = true, silent = true, desc = "Select backward WORD" })
vim.keymap.set({ 'v', 'x' }, { 'B', '<S-b>' }, 'B', { noremap = true, silent = true, desc = "Extend selection backward WORD" })

-- Alt+Shift+J / K and Shift+Arrows from Insert mode: start a selection and track the Insert origin.
vim.keymap.set('i', { '<M-S-j>', '<M-J>' }, function() start_selection_from_insert("j") end, { noremap = true, silent = true, desc = "Select line downward" })
vim.keymap.set('i', { '<M-S-k>', '<M-K>' }, function() start_selection_from_insert("k") end, { noremap = true, silent = true, desc = "Select line upward" })
vim.keymap.set('i', '<S-Down>',  function() start_selection_from_insert("j") end, { noremap = true, silent = true, desc = "Select line downward (Insert)" })
vim.keymap.set('i', '<S-Up>',    function() start_selection_from_insert("k") end, { noremap = true, silent = true, desc = "Select line upward (Insert)" })
vim.keymap.set('i', '<S-Left>',  function() start_selection_from_insert("b") end, { noremap = true, silent = true, desc = "Select word backward (Insert)" })
vim.keymap.set('i', '<S-Right>', function() start_selection_from_insert("w") end, { noremap = true, silent = true, desc = "Select word forward (Insert)" })

-- Join lines: J is taken by downward selection, so joining lives on gJ.
vim.keymap.set('n', 'gJ', 'J', { noremap = true, silent = true, desc = "Join Lines" })

-- Page moves that adapt to short files: <C-d>/<C-u> move the cursor half a page, <C-S-d>/<C-S-u>
-- a quarter. A page is the window height, or the file's line count when the whole file fits in
-- the window, so even a short file takes 2 (or 4) presses to cross. A count (5<C-d>) moves
-- exactly that many lines.
-- The cursor moves (j/k), not the view: the view stays put until the cursor reaches the
-- 'scrolloff' margin (8 lines) at the bottom/top edge, then scrolls just enough to keep that
-- margin. When the file's end/start is already on screen, the cursor runs to the last/first line.
local function page_move(key, divisor)
  return function()
    local win = vim.api.nvim_get_current_win()
    local amount = vim.v.count
    if amount == 0 then
      local page = vim.fn.getwininfo(win)[1].height
      -- Stop measuring as soon as the buffer exceeds one window height; measuring the full file
      -- forces Neovim to evaluate syntax/conceals (e.g. render-markdown.nvim) across every line.
      if vim.api.nvim_win_text_height(win, { max_height = page + 1 }).all <= page then
        page = vim.api.nvim_buf_line_count(0)
      end
      amount = math.max(1, math.floor(page / divisor))
    end
    vim.cmd("normal! " .. amount .. key)
  end
end
vim.keymap.set({ 'n', 'x' }, '<C-d>', page_move('j', 2), { noremap = true, silent = true, desc = "Move Down Half Page" })
vim.keymap.set({ 'n', 'x' }, '<C-u>', page_move('k', 2), { noremap = true, silent = true, desc = "Move Up Half Page" })
vim.keymap.set({ 'n', 'x' }, '<C-S-d>', page_move('j', 4), { noremap = true, silent = true, desc = "Move Down Quarter Page" })
vim.keymap.set({ 'n', 'x' }, '<C-S-u>', page_move('k', 4), { noremap = true, silent = true, desc = "Move Up Quarter Page" })

-- Guard against an accidental `dgg` when <C-d> is followed by gg.
vim.keymap.set('n', 'dgg', 'gg', { noremap = true, silent = true, desc = "Prevent accidental deletion from <C-d> + gg rollover" })

-- =========================================================================
-- 6. VS CODE-STYLE COPY / CUT / PASTE
-- =========================================================================
vim.keymap.set({ 'v', 'x', 's' }, { 'y', 'Y' }, visual_yank, { noremap = true, silent = true, desc = "Yank selection" })
vim.keymap.set({ 'v', 'x', 's' }, '<C-c>', visual_yank, { noremap = true, silent = true, desc = "Copy selection" })
vim.keymap.set('n', '<C-c>', 'yy', { noremap = true, silent = true, desc = "Copy Line" })
vim.keymap.set('i', '<C-c>', '<C-o>yy', { noremap = true, silent = true, desc = "Copy Line" })
vim.keymap.set({ 'v', 'x', 's' }, { 'd', 'x', '<C-x>' }, visual_cut, { noremap = true, silent = true, desc = "Cut selection" })
vim.keymap.set('n', '<C-x>', 'dd', { noremap = true, silent = true, desc = "Cut Line" })
vim.keymap.set('i', '<C-x>', '<C-o>dd', { noremap = true, silent = true, desc = "Cut Line" })
vim.keymap.set('i', '<C-v>', '<C-r>+', { noremap = true, silent = true, desc = "Paste" })
-- Command line and vim.ui.input prompts: the clipboard goes in as plain text (newlines are inserted,
-- not run). <C-q> still inserts a key literally.
vim.keymap.set('c', '<C-v>', '<C-r>+', { noremap = true, silent = true, desc = "Paste (Cmdline)" })

vim.keymap.set('n', '<leader>U', function()
  print("Updating plugins...")
  vim.cmd("Lazy update")
end, { noremap = true, silent = true, desc = "Update Plugins (Lazy)" })

-- =========================================================================
-- 7. TERMINALS (lua/terminals.lua, lazygit)
-- =========================================================================
-- lua/terminals.lua runs the terminals. It loads on first use: one of the keys or commands below,
-- or a terminal helper in this section.
local function Terminals()
  local terminals = require("terminals")
  if not terminals.configured then
    terminals.setup({
      size = 20, direction = "float", open_mapping = [[<C-\>]], float_opts = { border = "rounded" },
      persist_mode = false, -- always reopen ready to type
      auto_scroll = false, -- Neovim already follows output while the cursor is on the last line
      on_open = function(term)
        if _G.Update_Term_Winbar then _G.Update_Term_Winbar(term.window) end
        vim.cmd("startinsert!")
      end,
    })
  end
  return terminals
end

-- :ToggleTerm [direction=float|horizontal|vertical] [size=N] [dir=path] [name=title], with a count
-- for a numbered terminal (no count: toggle all open ones, or reopen the last ones).
vim.api.nvim_create_user_command("ToggleTerm", function(opts) Terminals().toggle_command(opts.args, opts.count) end,
  { count = true, nargs = "*", complete = function(...) return Terminals().complete(false)(...) end, desc = "Toggle a terminal" })
vim.api.nvim_create_user_command("ToggleTermToggleAll", function() Terminals().toggle_all() end,
  { bang = true, desc = "Close all terminals, or open them all" })
-- :[N]TermExec cmd='...' [go_back=0] [open=0] plus the :ToggleTerm arguments.
vim.api.nvim_create_user_command("TermExec", function(opts) Terminals().exec_command(opts.args, opts.count) end,
  { count = true, nargs = "*", complete = function(...) return Terminals().complete(true)(...) end, desc = "Run a command in a terminal" })
-- <C-\> toggles from Normal, Insert and Visual mode ([N]<C-\> for terminal N). Inside a terminal, the
-- module maps it in Terminal mode.
vim.keymap.set('n', [[<C-\>]], '<Cmd>execute v:count . "ToggleTerm"<CR>', { silent = true, desc = "Toggle Terminal" })
vim.keymap.set({ 'i', 'x', 's' }, [[<C-\>]], '<Esc><Cmd>ToggleTerm<CR>', { silent = true, desc = "Toggle Terminal" })

local _lazygit_instance = nil
function _lazygit_toggle()
  if not _lazygit_instance then
    _lazygit_instance = Terminals().new({ cmd = "lazygit", hidden = true, direction = "float" })
  end
  _lazygit_instance:toggle()
end
vim.keymap.set('n', '<leader>gg', '<cmd>lua _lazygit_toggle()<CR>', { noremap = true, silent = true, desc = "Toggle Lazygit" })

local function get_terms()
  return Terminals().get_all()
end

function _G.Update_Term_Winbar(win_id)
  if not win_id or not vim.api.nvim_win_is_valid(win_id) then return end
  local terms = get_terms()
  local bar = "  "
  for _, t in ipairs(terms) do
    if t.window and t.window == win_id then bar = bar .. "%#String# ● Term " .. t.id .. " %#Normal#  "
    else bar = bar .. "%#Comment# ○ Term " .. t.id .. " %#Normal#  " end
  end
  local buf = vim.api.nvim_win_get_buf(win_id)
  if vim.bo[buf].filetype == "terminals" then pcall(vim.api.nvim_set_option_value, 'winbar', bar, { win = win_id }) end
end

function _G.Term_New()
  local terms = get_terms()
  local max_id = 0
  for _, t in ipairs(terms) do if t.id > max_id then max_id = t.id end; if t:is_open() then t:close() end end
  vim.cmd((max_id + 1) .. "ToggleTerm direction=float")
  -- Closing the previous float runs stopinsert!, so Terminal mode ends once this mapping returns
  -- and the startinsert from on_open is dropped. Re-enter Terminal mode after that has happened.
  vim.schedule(function()
    if vim.bo.buftype == "terminal" then vim.cmd("startinsert!") end
  end)
end

function _G.Term_Next()
  local terms = get_terms()
  if #terms <= 1 then return end
  for i, t in ipairs(terms) do
    if t:is_open() then
      local next_term = terms[i + 1] or terms[1]
      t:close(); next_term:open(); vim.cmd("startinsert!")
      return
    end
  end
end

function _G.Term_Prev()
  local terms = get_terms()
  if #terms <= 1 then return end
  for i, t in ipairs(terms) do
    if t:is_open() then
      local prev_term = terms[i - 1] or terms[#terms]
      t:close(); prev_term:open(); vim.cmd("startinsert!")
      return
    end
  end
end

function _G.Term_Close()
  local terms = get_terms()
  if #terms == 0 then return end
  for i, t in ipairs(terms) do
    if t:is_open() then
      if #terms == 1 then t:shutdown()
      else
        local next_term = terms[i + 1] or terms[i - 1]
        t:shutdown(); next_term:open()
      end
      vim.defer_fn(function()
        local open_terms = get_terms()
        for _, remaining_t in ipairs(open_terms) do
          if remaining_t:is_open() and remaining_t.window and vim.api.nvim_win_is_valid(remaining_t.window) then
            _G.Update_Term_Winbar(remaining_t.window)
          end
        end
        vim.cmd("startinsert!")
      end, 50)
      return
    end
  end
end

vim.keymap.set('t', '<M-t>', '<cmd>lua _G.Term_New()<CR>', { noremap = true, silent = true })
vim.keymap.set('t', '<M-w>', '<cmd>lua _G.Term_Close()<CR>', { noremap = true, silent = true })
vim.keymap.set('t', '<M-]>', '<cmd>lua _G.Term_Next()<CR>', { noremap = true, silent = true })
vim.keymap.set('t', '<M-[>', '<cmd>lua _G.Term_Prev()<CR>', { noremap = true, silent = true })
-- Swallow <M-]> / <M-[> outside Terminal mode so Neovim does not fall back to <Esc>] / <Esc>[
-- (which triggers the ] / [ prefix in Normal mode, e.g. in the file explorer).
vim.keymap.set({ 'n', 'x', 'i' }, { '<M-]>', '<M-[>' }, '<Nop>', { silent = true, desc = "Ignore terminal-switch key outside Terminal mode" })
