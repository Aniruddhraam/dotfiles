# Neovim and Zsh Configuration

Two dotfiles in one repo: a Neovim setup (one `init.lua` plus a few Lua modules) and a Zsh setup. The Neovim setup is built on [lazy.nvim](https://github.com/folke/lazy.nvim). It targets **Neovim 0.13+** and is tuned for the [Ghostty](https://ghostty.org) terminal on Linux. Parts of it also handle macOS and Windows paths. The Zsh setup (`zshrc`) loads [Oh My Zsh](https://ohmyz.sh)'s library and plugins and the [Powerlevel10k](https://github.com/romkatv/powerlevel10k) prompt through the [antidote](https://antidote.sh) plugin manager, and is written for Linux.

## Repository layout

| File | Purpose |
| --- | --- |
| `init.lua` | The Neovim configuration, split into numbered sections (see below) |
| `lua/terminals.lua` | Numbered floating and split terminals (`<C-\>`, `:ToggleTerm`), built only on Neovim's API. It replaces toggleterm.nvim |
| `lua/python_tools.lua` | Picks the Python type checkers and linters for each project (`:PythonTools` shows them) |
| `lua/format_configs.lua` | Finds and caches each project's formatter configs, and picks the config or default every formatter uses (`:FormatConfigs` shows them) |
| `lua/vim_img.lua` | Shows image files, notebook plots and local Markdown images with Neovim's built-in `vim.ui.img`. It replaces image.nvim |
| `lua/load_image_nvim.lua` | Lets Molten draw its plots through `lua/vim_img.lua` |
| `after/ftplugin/python.lua` | Python buffer options (4-space indent, conform `formatexpr`) |
| `after/ftplugin/rust.lua` | Rust buffer options (a comment after code is not carried onto the next line) |
| `after/indent/python.lua` | Python indentation that uses treesitter to ignore brackets and `#` inside strings and comments |
| `shortcuts.md` | The shortcuts sheet that `?` opens as a read-only tab in any project |
| `formatters/` | Personal default styles, used only when a project has no config for that formatter: `oxfmt.json`, `clang-format.yaml`, `rustfmt.toml`, `taplo.toml`, `ruff.toml` |
| `lazy-lock.json` | Pinned plugin versions |
| `performance-upgrades.md` | Performance changes applied to this setup and the ones still suggested |
| `zshrc` | The Zsh configuration. Link it to `~/.zshrc` (see [Zsh configuration](#zsh-configuration)) |
| `zsh_plugins.txt` | The Zsh plugins antidote loads, in load order. Link it to `~/.zsh_plugins.txt` |
| `zshenv` | Loads the Cargo and Vite+ environments, also for scripts, and defers `/etc/zshrc` until after the instant prompt. Link it to `~/.zshenv` |
| `p10k.zsh` | The Powerlevel10k prompt configuration. Link it to `~/.p10k.zsh` |
| `ghostty_config` | The Ghostty configuration, including the `Ctrl+Alt+Shift+J` screen-dump binding. Link it to `~/.config/ghostty/config`. On a laptop with two GPUs, also see [Ghostty on the Intel GPU](performance-upgrades.md#ghostty-on-the-intel-gpu-outside-this-repo) |

## Neovim configuration

`init.lua` is split into numbered sections:

| Section | Contents |
| --- | --- |
| 0 | Startup tuning (bytecode cache, GC pause, disabled built-in plugins) and `PATH` setup |
| 1 | lazy.nvim bootstrap and the leader key (`Space`) |
| 2 | Plugin specifications |
| 3 | LSP server configuration (native `vim.lsp.config` / `vim.lsp.enable`) and the `Tool_Progress` notifier |
| 4 | Editor options, autocmds, file/layout guards, external-change watching, and jupytext sync |
| 5 | Commands and keymaps, plus `BinaryGuard` (binary, document and large-file handling) |
| 6 | VS Code-style copy / cut / paste |
| 7 | Terminals (`lua/terminals.lua`, lazygit) |

### Installation

```sh
git clone <repo-url> ~/.config/nvim
nvim
```

lazy.nvim bootstraps itself on first launch and installs the plugins. Run `:checkhealth` afterwards to see which external tools are missing. The `zshrc` in the same clone is installed separately; see [Zsh configuration](#zsh-configuration).

### Requirements

- Neovim 0.13 or newer, and `git`
- A [Nerd Font](https://www.nerdfonts.com) set in the terminal
- [`fzf`](https://github.com/junegunn/fzf), [`fd`](https://github.com/sharkdp/fd) and [`rg`](https://github.com/BurntSushi/ripgrep) (fuzzy finding, directory browsing and text search)
- `tree-sitter-cli`, a C compiler, `tar` and `curl` (treesitter parsers)
- Optional: `lazygit`, ImageMagick (`magick`) for images, `jupytext` / `jupyter` for notebooks, `duckdb` (or `pqrs` / `parquet-tools`) for previewing parquet files, LibreOffice (`soffice`) for `.docx` previews

See [Installing dependencies (Linux)](#installing-dependencies-linux) at the end of this file for the exact commands, which pick the fastest install source for each tool on Fedora.

### Language servers and formatters

Servers are enabled in section 3 and must be installed and on `PATH`. The config does not install them.

| Language | Server | Formatter |
| --- | --- | --- |
| TypeScript / JavaScript | `tsgo` (TypeScript 7's native server), `oxlint` | `oxfmt` |
| CSS, HTML, JSON, YAML, Markdown | | `oxfmt` |
| Python | `ty` and `ruff`, or the checkers and linters the project configures | `ruff format`, or `black` when the project's pyproject.toml has `[tool.black]` |
| C / C++ | `clangd` | `clang-format` |
| Rust | `rust-analyzer` | `rustfmt` |
| Go | `gopls` | `gofmt` |
| Java | `jdtls` | `google-java-format` |
| LaTeX | `texlab` | |
| TOML | `taplo` | `taplo` |

Format-on-save is on (via conform.nvim) and, in Git repositories, formats only the lines changed since the last commit, like `git clang-format`, for every formatter. The formatter runs once over the whole buffer with the project's config, and only its edits that touch a changed line are applied, so code that doesn't match the project's formatter (the Linux kernel's, for one) is left alone. Files outside Git and files not yet committed format whole. `:Format`, `<leader>cf` and `gq` always format the whole file or selection. Python and Go use their command-line formatter on save (the attached server formats with `:Format`); filetypes with only a language server format their changed lines where the server supports range formatting. Formatter errors show up as diagnostics and quickfix entries. Use `:ConformErrors` or `<leader>ce` to review them.

Every formatter that reads a config file uses the nearest one of its own between the file and its project root (the open project, else the Git root; outside a project, only the file's folder). A subfolder's config therefore overrides the root's. The project's config is passed exactly as written, with nothing overriding it. Files without one use your defaults in `formatters/`:

| Formatter | Project configs | Default |
| --- | --- | --- |
| `clang-format` | `.clang-format`, `_clang-format` | `formatters/clang-format.yaml` (tabs, width 4) |
| `rustfmt` | `.rustfmt.toml`, `rustfmt.toml` | `formatters/rustfmt.toml` (tabs, width 4) |
| `taplo` | `.taplo.toml`, `taplo.toml` | `formatters/taplo.toml` (taplo's defaults) |
| `ruff` / `black` | `.ruff.toml`, `ruff.toml`, `pyproject.toml` with `[tool.ruff]` or `[tool.black]` | `formatters/ruff.toml` (Ruff's defaults, Black's style) |
| `oxfmt` / Prettier | oxfmt configs (`.oxfmtrc.json`, `.oxfmtrc.jsonc`, `oxfmt.config.*`), Prettier configs (`.prettierrc*`, `prettier.config.*`, a `"prettier"` key in `package.json`) | `formatters/oxfmt.json` (2-space indent, double quotes, 100 columns), plus the project's `.editorconfig` |

Some project rules need more than passing the file along, and none of them are dropped silently:

- **Prettier configs** run the project's own Prettier (`node_modules/.bin/prettier`, or one on `PATH`), so every option and plugin applies. Without Prettier, oxfmt converts the config with `--migrate=prettier` into a cache directory (nothing is written to the project) and warns about any option it can't apply.
- **rustfmt** leaves off the `--edition` from Cargo.toml when the config sets its own `edition`. It runs nightly-only options (`imports_granularity` and the like) on nightly rustfmt when a rustup nightly toolchain is installed, and warns that they are skipped when it isn't.
- **Black** reads the exact `pyproject.toml` whose `[tool.black]` chose it. **taplo** runs from its config's folder so `[[rule]]` globs resolve as they do on the command line. **clang-format** reads the file itself, so `BasedOnStyle: InheritParentConfig` works. The Ruff server falls back to `formatters/ruff.toml` through its `configuration` setting.

Config locations are cached, so saving never searches the disk. Each project is scanned once in the background with `fd` (honouring `.gitignore`), at startup, on `:cd`, or when one of its files opens. After that, a folder and everything below it is rescanned when a file is created there: a new file saved from Neovim, an add, rename, move, copy or delete in the file explorer, or a change its watcher sees. Coming back to Neovim (focus) or leaving a terminal rescans the project to catch files made elsewhere. A lookup takes about 10 µs. Each config found shows as a bottom-right progress line (`✔ Found sub/.clang-format clang-format`), at startup or as soon as it appears. `:FormatConfigs` lists the project's configs and which one the current buffer uses, and `:FormatConfigs!` rescans first. Configs inside gitignored folders (`node_modules`, build output) are not cached.

In Python files, `ty` checks types and Ruff lints. A project that configures other tools gets those instead: mypy, pyright, basedpyright, pyrefly or zuban for types, flake8 or pylint for lint. The nearest folder with a config decides, tools come from the project's `.venv` before `PATH`, and `ty` still provides completion, hover and navigation. `:PythonTools` shows what a buffer uses. Run `:lsp restart` after changing a project's tools.

Python formats with `ruff format`, whose default style is Black's (88 columns, double quotes, magic trailing commas). Projects that format with Black get `black` instead: going up from the file to the project root, the nearest folder that configures either formatter decides. `[tool.black]` in pyproject.toml picks black. `[tool.ruff.format]` in pyproject.toml, `[format]` in `ruff.toml`, or any other Ruff config picks Ruff, and an explicit Ruff format section wins over a leftover `[tool.black]` in the same file. Each config's headers are reread only when it changes. `:ConformInfo` or `:FormatConfigs` shows which one a buffer uses. Black runs get 3 s before timing out instead of 1 s, since black needs about 0.8 s for a 3,000-line file.

Each Cargo workspace gets one rust-analyzer, shared by all of its member crates, and saving library code runs `cargo check` on the whole workspace. Dependency and std sources opened with go-to-definition join the server you came from instead of starting another one.

Rust files that no `mod` declaration reaches yet are still analysed. rust-analyzer normally marks them "unlinked-file" and skips them, so the config adds each one to rust-analyzer's `linkedProjects` as a standalone file, next to the projects it found itself. Such a file gets type checking, completion and hover against std. Its `crate::` paths and the crate's dependencies resolve once it is declared with `mod`.

### Plugins

| Area | Plugins |
| --- | --- |
| Appearance | tokyonight (OLED, transparent), lualine, bufferline, dropbar, noice (also draws the input prompts next to the cursor), nvim-highlight-colors, mini.indentscope, nvim-scrollbar, smear-cursor |
| Navigation | snacks.nvim (file explorer), aerial (code outline), fzf-lua, flash, which-key |
| Editing | blink.cmp, mini.pairs, mini.bufremove, conform, treesitter |
| Git | gitsigns, lazygit (in a floating terminal) |
| Diagnostics and debugging | trouble, nvim-dap with dap-ui and delve (Go) |
| Notebooks and media | molten-nvim, pdfpreview.nvim, render-markdown, rainbow_csv. Images are drawn by `lua/vim_img.lua` |
| Sessions | auto-session, alpha (dashboard) |

Most plugins load lazily, on a command, key, filetype, or `VeryLazy`. `pdfpreview.nvim` loads with the first PDF or `:Pdf…` command, and the image viewer with the first image file or Markdown buffer.

### Key features

- **Projects and sessions.** The dashboard and auto-session save and restore tabs and buffers per project. `<leader>p` restores an active project, and `<leader>fp` opens a recent one in the file explorer.
- **Sidebar layout.** The file explorer (Snacks Explorer) and Aerial keep fixed widths and never take over the window when the last file closes. `<M-e>` and `<M-S-e>` cycle focus between the tree, the code window and the outline. Searching the explorer with `/` skips dot-folders and heavy folders (`node_modules`, `target`, `build`, `dist`, `__pycache__`, `venv`); dotfiles are still found, and the tree itself is not filtered.
- **Tool progress.** Work that never arrives as LSP progress shows in the bottom-right corner in the same style: formatter runs (black, oxfmt, rustfmt and the rest), slow diagnostic re-checks after an edit (such as texlab's), jupytext and LibreOffice conversions, explorer background deletes, and lazy.nvim's update check.
- **Notebooks.** `.ipynb` files open as `py:percent` scripts through jupytext and are converted back on save. Molten runs cells inline.
- **Python indentation.** Enter indents like Vim's own Python indent: one level after a colon, a hanging indent inside brackets, and a dedent after `return`, `pass`, `break`, `continue` and `raise`. Brackets and `#` inside strings and comments are ignored, including in a docstring that is not closed yet, so `if c == "(":` no longer pushes the next line under the `(`.
- **Rust comments.** Enter or `o` on a line that ends in a comment, such as `println!("hi"); // note`, starts a normal line at the code's indent instead of another `//` under the first one. Lines that start with `//`, `///` or `//!` still continue the comment.
- **Images.** Image files open as pictures, and Molten plots and local Markdown images show inline, through the Kitty graphics protocol. Formats other than PNG are converted with ImageMagick. An image that is partly scrolled out of view is hidden until it fits again.
- **PDF and Word documents.** PDFs render page by page inside the buffer through the Kitty graphics protocol: `j`/`k` scroll, `h`/`l` pan, `+`/`-` zoom, `0` fits the width, `{n}G` jumps to a page and `q` closes. A `.docx` file offers to convert to PDF with LibreOffice for the same preview, or to open in the OS viewer. This needs a terminal that supports the Kitty graphics protocol, such as Ghostty.
- **Binary and large files.** Media, archives, `.xlsx` and `.pptx` files open in the OS viewer. Parquet, `.feather`, `.npy`, `.sqlite` and `.db` files show a text preview when a tool for them is installed (see [Optional tools](#optional-tools)). Compiled files and model weights (`.so`, `.exe`, `.pt`, `.onnx` and similar), other data files, and unknown binaries (found by a NUL-byte check) are refused with a notice. Files over 2 MB skip syntax, treesitter and LSP.
- **External changes.** Neovim's built-in `autoread` watcher picks up files changed or deleted on disk. A changed file reloads with a notification, and a deleted one stays open in memory, without the blocking E211 prompt.
- **Terminal buffers.** Terminals hide editor chrome and keep 10,000 lines of scrollback. A mouse drag, double-click or triple-click selects and copies to the system clipboard, then returns to the prompt unless the view is scrolled back. Terminals always reopen ready to type. Hold Shift while dragging to use Ghostty's own selection instead.
- **Links.** `gx` (built into Neovim) opens the URL, file path or LSP document link under the cursor with the system's default app. `Ctrl+Click` is Neovim 0.13's own mapping: it adds or removes a cursor for multi-cursor editing.
- **VS Code-style editing.** Shift+motion keys select, `Ctrl+C/X/V` copy, cut and paste, `Ctrl+Z` undoes and `Ctrl+S` saves. `Alt+c` toggles comments on the selection or the current line, in the comment syntax of the language under the cursor (`//` inside an HTML `<script>` block, `--` in a Lua code fence). Alt+h/j/k/l move the cursor without leaving Insert mode, `Alt+u` escapes, and `Alt+b` / `Alt+Backspace` delete backwards without dropping to Normal mode. On the command line and in input prompts, `Alt+u` / `Alt+j` cancel, and the cursor, word-delete and paste keys work as in Insert mode.

### Keymaps

The leader key is `Space`. Press it and wait to see every mapping in which-key. Press `?` in Normal mode, in any project, to open the full list (`shortcuts.md`) as a read-only, searchable tab; `?`, `q` or `<leader>w` closes it. The most useful ones:

| Key | Action |
| --- | --- |
| `<leader>f` / `<leader>F` | Find files / find text |
| `<C-f>` | Fuzzy find in the current file |
| `<leader>d`, `<leader>fd` | Browse directories |
| `<leader>p` / `<leader>fp` | Restore an active project / open a recent project |
| `<leader>h` | Save the session and return to the dashboard |
| `<leader>e` | Toggle the file explorer (adopts the file's project first if none is active) |
| `<leader>a` | Toggle the Aerial code outline |
| `<Tab>` / `<S-Tab>` | Next / previous buffer tab |
| `<leader>w` / `<leader>q` | Close the file or split / quit from the dashboard |
| `<leader>o` | Open the current file in the OS viewer |
| `gd`, `gr`, `gh` | LSP definition, references (fzf), hover |
| `<leader>ca` / `<leader>rn` | Code action / rename |
| `<leader>xx` | Diagnostics panel (Trouble) |
| `<leader>cf` / `<leader>ce` | Format the buffer or selection / formatter errors to quickfix |
| `<leader>gg` | Lazygit |
| `<leader>gb` | Toggle inline git blame |
| `<leader>G` | Open the git remote in the browser |
| `<leader>th` / `<leader>tv` | Horizontal / vertical terminal |
| `<C-\>` | Toggle a floating terminal |
| `<M-t>`, `<M-w>`, `<M-]>`, `<M-[>` | New / close / next / previous terminal (Terminal mode) |
| `<leader>mi`, `<leader>rc`, `<leader>ro` | Molten: init kernel, run cell, show output |
| `<leader>mp` | Toggle Markdown rendering |
| `<leader>uc` / `<leader>us` | Toggle cursor smear / scrollbar |
| `<leader>U` | Update plugins |

Debugging (Go/delve) uses `<leader>d…`:

| Key | Action |
| --- | --- |
| `dc` | Start or continue |
| `db` / `dB` | Toggle breakpoint / conditional breakpoint |
| `dn` / `di` / `do` | Step over / into / out |
| `dt` / `dT` | Debug the nearest test / rerun the last test |
| `du` / `dr` / `de` | Toggle the UI / REPL / evaluate an expression |
| `dq` | Terminate the session |

Search is literal by default: `/` (and `?` in Visual mode) are prefixed with `\V`. In Normal mode `?` opens the shortcuts sheet, so search backward with `/` and `N`. In the file explorer, Aerial and Trouble, help is on `g?`.

### Commands

| Command | Description |
| --- | --- |
| `:Format` | Format the buffer or visual selection |
| `:ConformErrors` | Load recent formatter errors into quickfix |
| `:FormatConfigs[!]` | List the project's formatter configs and the one this buffer uses (`!` rescans first) |
| `:PythonTools` | Show the Python type checkers and linters this buffer uses |
| `:AsyncDelete [path]` | Delete a file or folder in the background |
| `:CleanDeletedBuffers` | Close unmodified buffers whose file was deleted on disk |
| `:ClearProjects` | Remove the legacy project history file |
| `:[N]ToggleTerm [direction=float\|horizontal\|vertical] [size=N] [dir=path] [name=title]` | Toggle terminal N, or all open terminals |
| `:ToggleTermToggleAll` | Close every terminal, or open them all |
| `:[N]TermExec cmd='…' [go_back=0] [open=0]` | Run a command in terminal N (or the first one) |

### Customising

- Add or remove a plugin in the `require("lazy").setup({ ... })` table (section 2).
- Add a language server with a `vim.lsp.config("name", { ... })` block and a matching `vim.lsp.enable("name")` (section 3), and a formatter in `formatters_by_ft` in the conform spec.
- Toggle the extras (cursor smear, scrollbar, blame) with the `<leader>u…` and `<leader>gb` keys, or delete their specs to remove them.
- Update plugins with `:Lazy update` (or `<leader>U`), and commit `lazy-lock.json` to keep installs reproducible.
- Follow the comment conventions below when adding code.

#### Comment conventions

Comments in `init.lua`, `lua/` and the `after/` files follow one style:

- Explain *why*, not what the next line already says.
- Use complete sentences: capitalised, ending in a period. Plugin and section titles are short labels without a period.
- Wrap at 100 columns.
- Document functions with LuaLS annotations (`---` description, then `---@param` / `---@return`).
- Put long explanations above the code rather than trailing it. Short trailing comments are fine for a single option.
- Number steps (`1.`, `2.`) only when the order matters.

## Zsh configuration

`zshrc` is a single file that replaces `~/.zshrc`. It loads Oh My Zsh's library and plugins and Powerlevel10k through antidote, and sets up fzf-based completion and history, modern CLI replacements, and a few helper functions. Everything that depends on an optional tool is guarded with `command -v`, so a missing tool skips its block instead of breaking the shell.

### Zsh installation

```sh
ln -sf ~/.config/nvim/zshrc ~/.zshrc
ln -sf ~/.config/nvim/zsh_plugins.txt ~/.zsh_plugins.txt
ln -sf ~/.config/nvim/zshenv ~/.zshenv
ln -sf ~/.config/nvim/p10k.zsh ~/.p10k.zsh
chsh -s "$(command -v zsh)"
exec zsh
```

Install the [requirements](#zsh-requirements) first. `zshrc` sources `~/.p10k.zsh` when it exists, so the prompt looks the same on first launch. Run `p10k configure` to change it.

### Zsh requirements

- `zsh` and [antidote](https://antidote.sh), cloned to `~/.antidote`. On first start antidote clones everything in `zsh_plugins.txt` into `~/.cache/antidote`: Oh My Zsh (its library and the `git`, `sudo`, `copypath` and `copyfile` plugins), `fzf-tab`, `zsh-autosuggestions`, [`fast-syntax-highlighting`](https://github.com/zdharma-continuum/fast-syntax-highlighting), [Powerlevel10k](https://github.com/romkatv/powerlevel10k) and `zsh-completions`
- [`fzf`](https://github.com/junegunn/fzf) and [`zoxide`](https://github.com/ajeetdsouza/zoxide). Both are initialised through a cache (see below).
- Optional: `fd`, `bat`, `eza`, `rg` (previews and aliases), `lazygit`, `kitten` or `chafa` (`icat`), `uv`, `pnpm`
- Optional, for `extract` and `compress`: multithreaded archive tools such as `pigz`, `lbzip2`, `zstd`, `7z`. Each falls back to the standard tool when missing.
- Optional, for the DNS helpers: NetworkManager (`nmcli`), `dnscrypt-proxy`, `dig`, and `sudo`

See [Zsh and shell tools](#zsh-and-shell-tools-dnf-and-git) at the end of this file for the install commands.

### Zsh sections

`zshrc` has no numbering, but it reads top to bottom in this order:

| Part | Contents |
| --- | --- |
| Prompt | Powerlevel10k instant prompt, kept at the very top, then `/etc/zshrc` without its two slowest scripts (see [Startup order](#startup-order)) |
| Environment | `PATH` (`~/.local/bin`, `~/go/bin`, `~/.cargo/bin`, CUDA's and OpenMPI's `bin`), OpenMPI's libraries on `LD_LIBRARY_PATH`, build defaults (see [Builds](#builds)), the Oh My Zsh variables (`ZSH`, `ZSH_CUSTOM`, `ZSH_CACHE_DIR`) pointed at antidote's clone, `EDITOR` / `VISUAL` set to `nvim` |
| History and options | 50,000 entries in `~/.zsh_history`, shared across terminals, duplicates removed, secret-looking commands never written (see below), `AUTO_CD`, `AUTO_PUSHD`, no beep |
| Plugins | Loaded by antidote from `~/.zsh_plugins.txt`: Oh My Zsh's library, its `git` plugin, `fzf-tab`, `zsh-autosuggestions` (async, with its widgets bound once at the first prompt), Oh My Zsh's `sudo`, `copypath` and `copyfile`, `fast-syntax-highlighting` and Powerlevel10k, plus `zsh-completions` on `fpath`. antidote is autoloaded and only runs when the list changes; otherwise the shell sources the compiled static file `~/.zsh_plugins.zsh`. Oh My Zsh's magic functions (`url-quote-magic`, `bracketed-paste-magic`) are off. |
| fzf | `fd` as the file source, `bat` and `eza` previews, and the fzf key bindings loaded through `_cache_eval` |
| Aliases | Modern CLI replacements and shortcuts (see below) |
| Completion | Case-insensitive and partial matching, fzf-tab renders the menu, completions and the completion dump (`ZSH_COMPDUMP`) kept in `~/.cache/zsh` instead of `$HOME`. `compinit` rescans `fpath` (without the `compaudit` permission scan) only when one of its directories changed since the dump was written, and otherwise loads the dump as is |
| Archives | The `extract` and `compress` functions, with tab completion for `compress` |
| Bytecode | `~/.zshrc` and `~/.p10k.zsh` are compiled with `zcompile` whenever they change |
| Tooling | `pnpm` on `PATH`, the DNS mode helpers, the `uv` wrapper, `upall` and `clone` |
| Key bindings | `Alt+j` / `Alt+k` history search |
| zoxide | Initialised after everything else that defines commands, replacing `cd` |
| Tool paths | OpenCode's `bin` and the Vite+ environment (Node.js, pnpm and `vp` with its completion) |

`_cache_eval` caches the output of slow `eval "$(tool init)"` calls (fzf, zoxide) under `~/.cache/zsh` and regenerates it when the tool's binary changes. This keeps startup fast.

### Builds

`zshrc` sets build defaults for every shell, and `~/.cargo/config.toml` does the same for Rust (see [Rust toolchain](#rust-toolchain-rustup-and-cargo)):

| Setting | Effect |
| --- | --- |
| `MAKEFLAGS=-jN`, `CMAKE_BUILD_PARALLEL_LEVEL=N` | `make` and `cmake --build` use every CPU thread (N is read from `/proc/cpuinfo`). Pass `make -j1` for a Makefile that can't build in parallel. |
| `CMAKE_GENERATOR=Ninja` | New CMake build directories use Ninja. Existing ones keep the generator they were configured with. |
| `CMAKE_{C,CXX,CUDA}_COMPILER_LAUNCHER=ccache` | CMake compiles go through ccache, including CUDA. `gcc`, `cc`, `c++` and `clang` already do everywhere through Fedora's `/usr/lib64/ccache` wrappers on `PATH`. |
| `SCCACHE_CACHE_SIZE=20G` | Room for sccache's cache of Rust crates, instead of its default 10 GB. `~/.config/sccache/config` sets the same limit for servers started outside a shell (see [Rust toolchain](#rust-toolchain-rustup-and-cargo)). |
| `COMPILER_PATH=/usr/libexec/mold` | Links run by `gcc`, `clang` and `nvcc` use mold (that directory holds only an `ld` that is mold). `-fuse-ld=bfd` still picks GNU ld. The system `ld` stays GNU ld, so kernel-module builds such as `akmod-nvidia` are unaffected. |

Each setting is skipped when its tool is missing. Check the caches with `ccache -s` and `sccache --show-stats`.

### Startup order

Fedora's `/etc/zshrc` sources every `/etc/profile.d` script in each new terminal, which takes 45–60 ms, about 35 ms of it in `modules.sh` and `flatpak.sh`. zsh normally runs it before `~/.zshrc`, so the instant prompt could not appear until it finished.

In interactive non-login shells, `zshenv` sets `NO_GLOBAL_RCS` so zsh skips `/etc/zshrc`, and `zshrc` runs it itself, right after drawing the instant prompt. The prompt appears in about 5 ms instead of about 60 ms, and anything typed meanwhile runs once the shell is ready. `/etc/zshrc` and `/etc/profile.d` are read live, so distribution updates still apply.

Two scripts are left out of that run:

- `flatpak.sh` only adds Flatpak's folders to `XDG_DATA_DIRS`, which the desktop session has already done.
- `modules.sh` sets up Environment Modules. `module` and `ml` are small stand-ins that load it the first time either one is used.

Aliases, functions, key bindings and environment are otherwise the same as with the normal order. Login shells (SSH, console) keep the normal order and run every script. If a future `/etc/zshrc` words its loop differently, nothing is skipped and all the scripts run again.

Without `zshenv`, zsh simply runs `/etc/zshrc` first as usual.

### Aliases and functions

| Name | Description |
| --- | --- |
| `ll`, `la`, `lt` | `eza` with icons (`--icons=auto`; `ll` adds git status, `lt` is a two-level tree). Needs `eza`. `ls` stays the normal `ls`. |
| `cat`, `bcat` | `bat` without a pager. `man` pages also render through `bat`. Needs `bat`. |
| `grep` | Runs on `rg -uuu` whenever rg can give grep's result, including in pipes, and on GNU grep otherwise (see [grep](#grep)). Needs `rg`. |
| `rg` | Plain ripgrep, except that it never waits for input from a socket (see [grep](#grep)) |
| `v`, `vim` | `nvim` |
| `lg` | `lazygit` |
| `icat` | Show an image in the terminal through `kitten icat`, or `chafa` as a fallback |
| `sudo` | Defined with a trailing space so aliases still expand after it |
| `dfh`, `duh`, `ports` | `df -h`, a sorted one-level `du -h`, and `ss -tulpn` |
| `reload` | Restart the shell with `exec zsh` |
| `mkcd <dir>` | Create a directory and enter it |
| `cd`, `cdi` | zoxide's jump commands replace `cd` (`--cmd cd`); `cdi` picks a directory interactively |
| `extract <file>...` | Unpack almost any archive type, using the multithreaded tool when it is installed |
| `compress <type> <path> [level]` | Create an archive, e.g. `compress tar.zst mydir -19`. Press `Tab` to list types and levels. |
| `ffmpeg` | Encodes video on the GPU: `libx264`, `libx265` and the AV1 software encoders (and ffmpeg's default `libx264` for `.mp4`, `.m4v`, `.mkv` and `.mov` outputs) become NVENC, or Quick Sync when the NVIDIA driver isn't loaded. `-crf`, `-preset` and `-tune` are translated to the hardware encoder's options. `FFMPEG_HW=nvenc\|qsv` picks the family; `FFMPEG_SOFTWARE=1` or `command ffmpeg` runs plain ffmpeg. Scripts never see the function. |
| `dnsplain` / `portal-mode` | Point `/etc/resolv.conf` at the network's own DHCP DNS, for captive-portal logins. `portal-mode` also opens `http://neverssl.com` in the default browser after 1 second. |
| `dnssecure` / `secure-mode` | Switch back to the local `dnscrypt-proxy` resolver (Cloudflare DoH upstream) and check that it resolves. `dnsodoh` is an alias for the old name. |
| `dnsstatus` | Show the active DNS mode and time a lookup |
| `uv add <pkg>` | Outside any project, first creates a bare `pyproject.toml`, then runs the normal `uv add`. Everything else passes straight through. |
| `uv run <name>` | Runs `<name>.py` when `<name>` is not a file, a command on `PATH` or a project script, so `uv run Q10` runs `Q10.py` |
| `upall` | Updates every tool the setup uses, in turn, and lists any step that failed: `dnf`, the Go toolchain, `gup` (building the Go tools for x86-64-v3), Node.js and pnpm through Vite+ (when `vp` is installed), the global pnpm packages (`--latest`), the `tsgo` link to TypeScript 7's native binary, `rustup`, `cargo install-update`, texlab (from its GitHub releases), uv's own Pythons, `uv tool` (including ty), the compiled black build, duckdb, Claude Code, OpenCode, Codex, antidote and the Zsh plugins, the Neovim plugins and treesitter parsers (this rewrites `lazy-lock.json`), and `flatpak` |
| `clone <repo>` | `git clone`, then `cd` into the result. Takes a URL, `owner/repo`, or a bare name for `github.com/Aniruddhraam/<repo>`; extra arguments go to `git clone`. |

The DNS helpers rewrite `/etc/resolv.conf` with `sudo`. They assume `dnscrypt-proxy` runs in both modes and only the resolver file changes.

### grep

`grep` is a function that translates the grep command line into ripgrep flags. It runs `rg -uuu` (no ignore files; hidden and binary files included, so it searches the same files grep does) whenever rg can produce grep's result, and GNU grep otherwise.

- Flags: `-i -y -v -w -x -c -l -L -n -H -h -o -q -s -a -b -Z -r -R -I -E -F -G -P`, `-e`, `-m`, `-A`/`-B`/`-C`, `-NUM`, their long forms, `--color`, `--include`, `--exclude`, `--exclude-dir` and `--binary-files`. Any other flag uses GNU grep.
- Patterns: basic and `-E` regexes are rewritten into rg syntax, so `\|`, `\(` and `\{` stay operators and bare `|`, `(` and `{` stay literal. Back-references, `[[]`-style brackets, GNU-only escapes and newline-separated pattern lists use GNU grep.
- At the terminal, rg adds smart case and its grouped, line-numbered output. With no file and the terminal as input, it searches the current directory instead of waiting for input.
- Piped or captured output stays plain grep lines with grep's case rules, and rg's "binary file matches" notice goes to stderr, as grep's does.
- `grep` and `rg` ignore stdin when it is a socket. Claude Code leaves a silent one there when a command contains a heredoc, and a search without a path would otherwise wait on it forever. `rg` then searches the current directory, and `grep` sees empty input. Pipes and redirected files work as usual.

Scripts never see these functions. Use `command grep` for GNU grep at the prompt.

### History filter

A `zshaddhistory` hook drops commands that look like they carry a secret before they reach `~/.zsh_history`: assignments to variables whose names contain `TOKEN`, `SECRET`, `PASSWORD`, `PASSWD`, `API_KEY` or `BW_SESSION`; `--password`, `--token`, `--api-key` and `--secret` flags; `Authorization: Bearer` headers; and values starting with `ghp_`, `gho_`, `github_pat_`, `sk-ant-`, `xoxb-`, `xoxp-` or `AKIA`. The command still runs. Starting a command with a space also keeps it out of history (`HIST_IGNORE_SPACE`).

### Zsh key bindings

| Key | Action |
| --- | --- |
| `Ctrl+R` / `Ctrl+T` / `Alt+C` | fzf history, file and directory search |
| `Alt+j` / `Alt+k` | Down / up through history, matching what is already typed (same as the Neovim mappings) |
| `Ctrl+Alt+Shift+J` | Open Ghostty's screen dump (sent by the Ghostty binding; inside Neovim, a terminal buffer's own scrollback) |
| `Tab` | fzf-tab completion menu. `<` and `>` switch completion groups. |

`Ctrl+Alt+Shift+J` needs this binding from `ghostty_config` in `~/.config/ghostty/config`, in place of Ghostty's default `write_screen_file:open`. The binding writes the screen to `/tmp/<id>/screen.txt` and types the key, the file's path, then `Ctrl+Alt+Shift+K`. At the prompt, zsh opens that file. Inside Neovim, Ghostty's screen is the whole editor, so Neovim opens a terminal buffer's own scrollback instead; in other buffers it opens Ghostty's file.

```
keybind = ctrl+alt+shift+j=text:\x1b[106;8u
keybind = chain=write_screen_file:paste,plain
keybind = chain=text:\x1b[107;8u
```

### Zsh customising

- Change the prompt with `p10k configure` or by editing `p10k.zsh` (linked to `~/.p10k.zsh`).
- Add or remove plugins in `zsh_plugins.txt` (an Oh My Zsh plugin is `ohmyzsh/ohmyzsh path:plugins/<name>`). The next shell rebuilds `~/.zsh_plugins.zsh` and clones anything new. Keep `fzf-tab` before `zsh-autosuggestions` and `fast-syntax-highlighting`, since it must load before plugins that wrap ZLE widgets.
- URLs are not escaped as you type or paste them (the magic functions are off), so quote any URL containing `?`, `&` or `=`.
- `grep` runs on ripgrep where it can (see [grep](#grep)). Call `command grep` when you need GNU grep.
- Edit the package list in `upall` to match the global `pnpm` packages you keep.
- Cached `tool init` output lives in `~/.cache/zsh`. Delete a file there to force it to regenerate.
- The `PNPM_HOME` block and the OpenCode and Vite+ lines at the end hold absolute paths written by their installers. Change them if the home directory differs.
- The commented-out options near the top of the file are Oh My Zsh's stock template. The longer blocks (`extract`, `compress`, `ffmpeg`, bytecode and DNS) are headed by `# ====` banners, the rest by plain comments.

## Installing dependencies (Linux)

This section covers every item from [Requirements](#requirements), [Language servers and formatters](#language-servers-and-formatters) and [Zsh requirements](#zsh-requirements). It is written for Fedora. Each tool uses the fastest source available: **native compiled binaries** (Rust, Go, C/C++) from `dnf`, `cargo` or `go install`, and JavaScript tooling from `pnpm`. Where a tool has a compiled replacement for a slower default, that one is used.

### Faster tools than the defaults

The config prefers compiled tools over Neovim's built-in or scripted equivalents:

| Tool | Replaces | Why it is faster | Used by |
| --- | --- | --- | --- |
| `rg` (ripgrep) | `grep`, `:vimgrep` | Multi-threaded, respects `.gitignore`, and skips binary files | fzf-lua text search (`<leader>F`) |
| `fd` | `find` | Parallel directory walk with sane ignore defaults | File and directory browsing (`<leader>f`, `<leader>d`), formatter config scans |
| `fzf` | Vimscript/Lua pickers | A compiled Go finder that streams results without building Lua tables | All of fzf-lua |
| `oxlint` / `oxfmt` | ESLint / Prettier | Rust implementations, usually an order of magnitude faster | JS/TS linting and formatting |
| `tsgo` (TypeScript 7) | `vtsls`, `typescript-language-server` | TypeScript 7's compiler and language server are a native Go binary. `upall` links it as `~/.local/bin/tsgo`, so it starts without Node. As of 7.1.2 (December 2026) it has no refactor code actions | JS/TS language server |
| `ty` | `basedpyright`, `pyright` | A Rust type checker and language server from Astral, installed with `uv tool`, with no Node runtime | Python language server |
| antidote static file, `fast-syntax-highlighting` | Oh My Zsh's loader, `zsh-syntax-highlighting` | Plugins load from one compiled file, and highlighting is faster | Zsh startup and typing |
| mypyc-compiled `black` | Pure-Python `black` | About 1.6x faster per format. `upall` builds it with mypyc when PyPI has no compiled wheel for the system Python | Python formatting |
| `black`, `jupytext` via `uv` | `pip` installs | Isolated tool environments, installed in seconds | Python formatting and notebooks |
| `magick` | `convert` (ImageMagick 6) | Current ImageMagick 7 CLI | Image viewer (`lua/vim_img.lua`) |
| `mold` | GNU ld, rust-lld | A parallel linker, much faster on large binaries | C, C++, CUDA and Rust links (see [Builds](#builds)) |
| `ccache`, `sccache` | Uncached compiles | Repeat compiles of unchanged sources come from a cache: ccache for C, C++ and CUDA, sccache for Rust crates | C/C++/CUDA builds, Cargo builds and `cargo install` |
| Ninja | Make, for CMake projects | Faster dependency scanning and full parallelism by default | CMake builds |

### System packages (`dnf`)

These are best from the distribution: they are C/C++/Go/Rust binaries built and updated by Fedora.

```sh
sudo dnf install -y git neovim gcc make \
    fzf fd-find ripgrep jq tree-sitter-cli \
    clang clang-tools-extra \
    cmake ninja-build mold ccache sccache \
    ImageMagick
```

`clang-tools-extra` provides `clangd` and `clang-format`, and `upall` uses `jq` to read GitHub releases. Install a Nerd Font separately, from your font package or by unpacking it into `~/.local/share/fonts` and running `fc-cache -f`.

### Zsh and shell tools (`dnf` and `git`)

Package names below are for Fedora and may differ elsewhere.

```sh
sudo dnf install -y zsh bat eza zoxide chafa \
    pigz lbzip2 zstd lz4 lzop brotli 7zip
```

Clone antidote. The first shell then clones Oh My Zsh, the plugins and Powerlevel10k listed in `zsh_plugins.txt`:

```sh
git clone --depth=1 https://github.com/mattmc3/antidote.git ~/.antidote
```

`fzf`, `fd` and `rg` come from the [system packages](#system-packages-dnf) above. `uv` and `pnpm` are covered in their own sections. The DNS helpers need `dnscrypt-proxy` configured separately; they only switch `/etc/resolv.conf`.

### Rust toolchain (`rustup` and `cargo`)

Install Rust with [rustup](https://rustup.rs), then add the components and the Cargo-built tools:

```sh
rustup component add rust-analyzer rustfmt clippy
cargo install --locked taplo-cli pqrs
cargo install --locked cargo-update   # provides `cargo install-update`, which upall runs
cargo install --locked --git https://github.com/latex-lsp/texlab \
    --tag "$(curl -fsSL https://api.github.com/repos/latex-lsp/texlab/releases/latest | jq -r .tag_name)" texlab
```

Cache and link every Cargo build with sccache and mold (both from `dnf`, see [System packages](#system-packages-dnf)) through `~/.cargo/config.toml`:

```toml
[build]
rustc-wrapper = "sccache"

# Rust links with its bundled rust-lld on this target by default; the later -fuse-ld=mold overrides that.
[target.x86_64-unknown-linux-gnu]
rustflags = ["-C", "link-arg=-fuse-ld=mold"]
```

sccache skips incremental crates (your own crate in debug builds), so it speeds up dependencies and `cargo install`.

Its server keeps the cache limit it started with. One started outside a shell, such as by rust-analyzer in a Neovim opened from the desktop, doesn't see the `SCCACHE_CACHE_SIZE` that `zshrc` sets, so give it the same 20 GB in `~/.config/sccache/config`, then run `sccache --stop-server`:

```toml
[cache.disk]
size = 21474836480 # 20 GiB
```

texlab stopped publishing to crates.io at 4.3.2, so it is built from its latest GitHub release tag instead, which the command above looks up; `upall` rebuilds it whenever a newer release appears. `cargo binstall` (if installed) downloads prebuilt binaries instead of compiling: `cargo binstall taplo-cli pqrs`. `pqrs` is optional and only used to preview parquet files. Make sure `~/.cargo/bin` is on `PATH`. The config prepends it automatically.

### Go tools (`go install` and `gup`)

Install Go from `dnf install golang` or from [go.dev/dl](https://go.dev/dl). Then install the Go tools and keep them current with [gup](https://github.com/nao1215/gup):

```sh
go install github.com/nao1215/gup@latest
go install golang.org/x/tools/gopls@latest
go install github.com/go-delve/delve/cmd/dlv@latest
go install github.com/jesseduffield/lazygit@latest

gup list                   # show installed Go binaries and their versions
GOAMD64=v3 gup update      # update all of them to the latest release, built for x86-64-v3
```

`gofmt` ships with Go itself. Binaries land in `~/go/bin`, which the config adds to `PATH`. `upall` also keeps the Go toolchain current: it downloads a newer release through its `golang.org/dl` wrapper into `~/sdk/<version>` and points `~/.local/bin/go` and `gofmt` at it, before `gup update` rebuilds the Go tools. It builds them with `GOAMD64=v3` (AVX2, BMI2, FMA), so they need a Haswell-or-newer x86-64 CPU; prefix the `go install` lines above with `GOAMD64=v3` to match.

### JavaScript tooling (`pnpm`)

This setup gets Node.js and `pnpm` from [Vite+](https://viteplus.dev), which `upall` keeps current. Without it, install `pnpm` with `dnf install pnpm` or the [standalone script](https://pnpm.io/installation). Run `pnpm setup` once, then:

```sh
pnpm add -g typescript oxlint oxfmt
```

This gives `tsc`, `oxlint` and `oxfmt` in `~/.local/share/pnpm/bin`. `tsc` is TypeScript 7, whose language server (`tsc --lsp`) Neovim uses. pnpm's `tsc` is a Node script that execs the native binary, so run `upall` once (or its `_upall_tsgo_link` step) to link that binary as `~/.local/bin/tsgo`; until then Neovim starts the server through `tsc`. Update them with `upall`, which runs `pnpm update -g --latest`: plain `pnpm update -g` stays inside each package's caret range, which for a 0.x version such as oxfmt never leaves the minor version. pnpm also waits until a release is about a day old before installing it.

### Python tools (`uv`)

Install [uv](https://docs.astral.sh/uv/) (`dnf install uv` or its install script). Each tool gets its own isolated environment:

```sh
uv tool install --python /usr/bin/python3 black
uv tool install ty             # Python language server
uv tool install jupytext
uv tool install jupyter-core   # provides the `jupyter` command used for notebook upgrades
uv tool install ruff           # default Python formatter and linter (black formats [tool.black] projects)
```

Update everything with `upall` (it runs `uv tool upgrade --all`). If `jupytext` is missing, the config falls back to `uvx jupytext` automatically.

`black --version` should say `compiled: yes`. PyPI only has mypyc-compiled black wheels for the Python versions black has released for, and the pure-Python fallback is about 1.6x slower. If it says `compiled: no`, PyPI has no compiled wheel for the system Python yet, so build the compiled version from source:

```sh
HATCH_BUILD_HOOKS_ENABLE=1 MYPYC_OPT_LEVEL=3 MYPYC_DEBUG_LEVEL=0 \
  uv tool install --reinstall --no-cache --python /usr/bin/python3 --no-binary-package black black
```

`upall` does this by itself whenever `black` is not the compiled build on the system Python, and switches back to the published wheels once they exist.

### Optional tools

- **Java.** `jdtls` and `google-java-format` are only needed for Java work. Download the [Eclipse JDT LS](https://github.com/eclipse-jdtls/eclipse.jdt.ls) release and the [google-java-format](https://github.com/google/google-java-format/releases) jar, and put wrapper scripts named `jdtls` and `google-java-format` on `PATH`.
- **Document previews.** `.docx` files are converted to PDF with LibreOffice: `sudo dnf install -y libreoffice-writer` provides `soffice`.
- **Data previews.** `duckdb` is the preferred previewer for parquet files. Install the CLI with its official script (`curl https://install.duckdb.org | sh`), which links it into `~/.local/bin`; `upall` reruns it when a newer release is out. The config falls back to `pqrs`, then `parquet-tools`, then Python with `pyarrow` and `pandas`. The other previews need `python3` with the same two packages (`.feather`) or `numpy` (`.npy`), and `sqlite3` (`.sqlite`, `.db`; the schema only).

### Verify

```sh
for t in nvim git tree-sitter jq zsh fzf fd rg bat eza zoxide lazygit magick soffice clangd clang-format \
         rust-analyzer rustfmt gopls gofmt dlv texlab taplo \
         tsgo ty ruff oxlint oxfmt black jupytext; do
  command -v "$t" >/dev/null && echo "ok      $t" || echo "MISSING $t"
done
```

Then open Neovim and run `:checkhealth` and `:Lazy`. In a new Zsh session, `reload` should start without errors and `ll` should list files with icons.

