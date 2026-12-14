-- Image rendering on top of Neovim 0.13's built-in `vim.ui.img` (Kitty graphics protocol).
--
-- Handles standalone image buffers (*.png..*.svg), Molten inline notebook plots (through
-- lua/load_image_nvim.lua), and local Markdown inline images. Reserves space with extmark virtual
-- lines, follows scrolling, resizing, window/tab switches, and floating-window overlaps, converts
-- non-PNG formats via ImageMagick (`magick`/`convert`), and hides partly clipped images explicitly
-- with a dimmed indicator because `vim.ui.img` cannot crop source rectangles.

local M = {}

local NS = vim.api.nvim_create_namespace("vim_img")
local PNG_SIG = "\137PNG\r\n\26\n"
local CACHE_DIR = vim.fn.stdpath("cache") .. "/vim_img"
local IMAGE_EXTS = {
  png = true, jpg = true, jpeg = true, gif = true, webp = true,
  avif = true, bmp = true, tiff = true, ico = true, svg = true,
}
local MULTIFRAME_EXTS = { gif = true, ico = true, tiff = true, webp = true }

local DEFAULT_OPTS = {
  max_width = nil, ---@type integer?
  max_height = nil, ---@type integer?
  max_width_window_percentage = 90,
  max_height_window_percentage = 80,
}

---@class VimImgTermSize
---@field screen_x number
---@field screen_y number
---@field screen_cols number
---@field screen_rows number
---@field cell_width number
---@field cell_height number

---@class VimImgEntry
---@field id string
---@field path string
---@field owner string "molten"|"viewer"|"markdown"
---@field buf integer
---@field win integer?
---@field x integer 0-based column offset within window content area
---@field y integer 0-based line number in buffer (anchor line for virtual padding)
---@field with_virtual_padding boolean
---@field max_width integer?
---@field max_height integer?
---@field max_width_pct integer
---@field max_height_pct integer
---@field png_bytes string?
---@field px_w integer
---@field px_h integer
---@field load_err string?
---@field desired_w integer?
---@field desired_h integer?
---@field active boolean Whether this image should currently be rendered
---@field placement_id integer? Active `vim.ui.img` placement id
---@field placed_rect { row: integer, col: integer, width: integer, height: integer, zindex: integer }?
---@field extmark_id integer?
---@field reserved_rows integer?
---@field indicator_text string?

---@type table<string, VimImgEntry>
local entries = {}
---@type table<integer, string[]> markdown buffer -> image ids
local md_buf_ids = {}
local autocmds_registered = false
local refresh_pending = false
---@type VimImgTermSize?
local cached_term_size = nil
---@type boolean?
local cached_supported = nil
local warned_no_magick = false

--- Query terminal pixel and cell dimensions via TIOCGWINSZ, falling back to an 8x16 cell ratio
--- when running headless or when the TTY does not report pixel dimensions (e.g. SSH).
---@return VimImgTermSize
local function query_term_size()
  local cols, rows = math.max(1, vim.o.columns), math.max(1, vim.o.lines)
  local fallback = {
    screen_x = cols * 8,
    screen_y = rows * 16,
    screen_cols = cols,
    screen_rows = rows,
    cell_width = 8,
    cell_height = 16,
  }
  local ok_ffi, ffi = pcall(require, "ffi")
  if not ok_ffi then return fallback end

  local tiocgwinsz
  if vim.fn.has("linux") == 1 then
    tiocgwinsz = 0x5413
  elseif vim.fn.has("mac") == 1 or vim.fn.has("bsd") == 1 then
    tiocgwinsz = 0x40087468
  else
    return fallback
  end

  pcall(ffi.cdef, [[
    typedef struct {
      unsigned short row;
      unsigned short col;
      unsigned short xpixel;
      unsigned short ypixel;
    } vim_img_winsize;
    int ioctl(int, unsigned long, ...);
  ]])

  local ok_sz, sz = pcall(ffi.new, "vim_img_winsize")
  if not ok_sz then return fallback end
  local ok_io, rc = pcall(ffi.C.ioctl, 1, tiocgwinsz, sz)
  if not ok_io or rc ~= 0 or sz.col == 0 or sz.row == 0 then return fallback end

  local xpixel, ypixel = sz.xpixel, sz.ypixel
  if xpixel == 0 or ypixel == 0 then
    xpixel = sz.col * 8
    ypixel = sz.row * 16
  end
  return {
    screen_x = xpixel,
    screen_y = ypixel,
    screen_cols = sz.col,
    screen_rows = sz.row,
    cell_width = xpixel / sz.col,
    cell_height = ypixel / sz.row,
  }
end

--- Return cached terminal pixel/cell metrics.
---@return VimImgTermSize
function M.get_term_size()
  if not cached_term_size then cached_term_size = query_term_size() end
  return cached_term_size
end

--- Check once per session whether the active UI supports `vim.ui.img`.
---@return boolean
local function is_supported()
  if cached_supported ~= nil then return cached_supported end
  if #vim.api.nvim_list_uis() == 0 then return false end
  local ok, sup = pcall(vim.ui.img._supported, { timeout = 500 })
  cached_supported = ok and sup == true
  return cached_supported
end

--- Override protocol support detection (used by headless tests).
---@param val boolean?
function M._set_supported(val)
  cached_supported = val
end

--- Read a 32-bit big-endian unsigned integer from `bytes` starting at 1-based offset `pos`.
---@param bytes string
---@param pos integer
---@return integer
local function read_u32_be(bytes, pos)
  local b1, b2, b3, b4 = bytes:byte(pos, pos + 3)
  return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

--- Parse PNG pixel dimensions from raw PNG bytes, returning nil if invalid.
---@param bytes string
---@return integer? width
---@return integer? height
local function png_dimensions(bytes)
  if type(bytes) ~= "string" or #bytes < 24 then return nil, nil end
  if bytes:sub(1, 8) ~= PNG_SIG then return nil, nil end
  if bytes:sub(13, 16) ~= "IHDR" then return nil, nil end
  local w = read_u32_be(bytes, 17)
  local h = read_u32_be(bytes, 21)
  if w <= 0 or h <= 0 then return nil, nil end
  return w, h
end

--- Read raw file bytes from disk.
---@param path string
---@return string?
local function read_bytes(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

--- Convert a non-PNG image file to a cached PNG via ImageMagick (`magick` or `convert`).
---@param path string
---@param stat table
---@return string? png_bytes
---@return string? err
local function convert_to_png(path, stat)
  local tool = vim.fn.executable("magick") == 1 and "magick"
    or (vim.fn.executable("convert") == 1 and "convert" or nil)
  if not tool then
    if not warned_no_magick then
      warned_no_magick = true
      vim.notify("vim_img: ImageMagick (`magick`) is required to display non-PNG images.", vim.log.levels.WARN)
    end
    return nil, "ImageMagick (`magick`) not installed"
  end

  vim.fs.mkdir(CACHE_DIR, { parents = true })
  local key = vim.fn.sha256(("%s:%d:%d"):format(path, stat.mtime.sec, stat.size))
  local out_path = CACHE_DIR .. "/" .. key .. ".png"
  if vim.uv.fs_stat(out_path) then
    local cached = read_bytes(out_path)
    if cached and png_dimensions(cached) then return cached, nil end
  end

  local ext = (path:match("%.([^./]+)$") or ""):lower()
  local cmd = { tool }
  if ext == "svg" then
    vim.list_extend(cmd, { "-background", "none", "-density", "150", path })
  elseif MULTIFRAME_EXTS[ext] then
    table.insert(cmd, path .. "[0]")
  else
    table.insert(cmd, path)
  end
  table.insert(cmd, "png:" .. out_path)

  local ok, res = pcall(function() return vim.system(cmd, { text = true }):wait(15000) end)
  if not ok or res.code ~= 0 then
    local err = ok and vim.trim(res.stderr or ("exit " .. tostring(res.code))) or tostring(res)
    return nil, "Image conversion failed: " .. err
  end
  local bytes = read_bytes(out_path)
  if not bytes or not png_dimensions(bytes) then
    return nil, "Converted file is not a valid PNG"
  end
  return bytes, nil
end

--- Load PNG bytes and pixel dimensions for any supported image format.
---@param path string
---@return string? png_bytes
---@return integer px_w
---@return integer px_h
---@return string? err
local function load_png(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then return nil, 0, 0, "File not found: " .. path end

  local raw = read_bytes(path)
  if not raw or raw == "" then return nil, 0, 0, "Empty image file" end
  local w, h = png_dimensions(raw)
  if w and h then return raw, w, h, nil end

  local converted, err = convert_to_png(path, stat)
  if not converted then return nil, 0, 0, err end
  local cw, ch = png_dimensions(converted)
  if not cw or not ch then return nil, 0, 0, "Could not read converted PNG dimensions" end
  return converted, cw, ch, nil
end

--- Fit an image of pixel size `(px_w, px_h)` into `(max_cols, max_rows)` cells while keeping its
--- visual aspect ratio intact.
---@param px_w integer
---@param px_h integer
---@param max_cols number
---@param max_rows number
---@return integer cols
---@return integer rows
local function fit_cells(px_w, px_h, max_cols, max_rows)
  if px_w <= 0 or px_h <= 0 then return 1, 1 end
  local ts = M.get_term_size()
  local nat_cols = px_w / ts.cell_width
  local nat_rows = px_h / ts.cell_height
  local scale = math.min(1, max_cols / nat_cols, max_rows / nat_rows)
  local cols = math.max(1, math.floor(nat_cols * scale + 0.5))
  local rows = math.max(1, math.floor(nat_rows * scale + 0.5))
  if cols > max_cols then cols = math.max(1, math.floor(max_cols)) end
  if rows > max_rows then rows = math.max(1, math.floor(max_rows)) end
  return cols, rows
end

--- Compute the 1-indexed screen bounds of a window's text area (excluding borders, winbar,
--- sign/number gutter, adjacent splits, and statusline).
---@param win integer
---@return { top: integer, bottom: integer, left: integer, right: integer, width: integer, height: integer, zindex: integer }?
local function win_content_rect(win)
  if not win or not vim.api.nvim_win_is_valid(win) then return nil end
  local wi = vim.fn.getwininfo(win)[1]
  if not wi then return nil end
  local cfg = vim.api.nvim_win_get_config(win)
  local btop, bleft = 0, 0
  if cfg.relative ~= "" and type(cfg.border) == "table" then
    local top_cell = cfg.border[2]
    local left_cell = cfg.border[8]
    if type(top_cell) == "table" then top_cell = top_cell[1] end
    if type(left_cell) == "table" then left_cell = left_cell[1] end
    if top_cell and top_cell ~= "" then btop = 1 end
    if left_cell and left_cell ~= "" then bleft = 1 end
  end
  local top = wi.winrow + btop + (wi.winbar or 0)
  local height = math.max(0, wi.height)
  local left = wi.wincol + bleft + (wi.textoff or 0)
  local width = math.max(0, wi.width - (wi.textoff or 0))
  if height == 0 or width == 0 then return nil end
  return {
    top = top,
    bottom = top + height - 1,
    left = left,
    right = left + width - 1,
    width = width,
    height = height,
    zindex = cfg.zindex or 0,
  }
end

--- Compute the outer screen bounding box of a floating window (including borders) for overlap checks.
---@param win integer
---@return { top: integer, bottom: integer, left: integer, right: integer, zindex: integer }?
local function float_outer_rect(win)
  local wi = vim.fn.getwininfo(win)[1]
  if not wi then return nil end
  local cfg = vim.api.nvim_win_get_config(win)
  if cfg.relative == "" or cfg.hide then return nil end
  local btop, bbot, bleft, bright = 0, 0, 0, 0
  if type(cfg.border) == "table" then
    local function has(idx)
      local c = cfg.border[idx]
      if type(c) == "table" then c = c[1] end
      return c and c ~= ""
    end
    if has(2) then btop = 1 end
    if has(6) then bbot = 1 end
    if has(8) then bleft = 1 end
    if has(4) then bright = 1 end
  end
  return {
    top = wi.winrow,
    bottom = wi.winrow + wi.height + btop + bbot - 1,
    left = wi.wincol,
    right = wi.wincol + wi.width + bleft + bright - 1,
    zindex = cfg.zindex or 50,
  }
end

--- Return whether any visible higher-or-equal-zindex floating window in the current tabpage overlaps
--- the given 1-indexed screen rectangle.
---@param owner_win integer
---@param owner_zindex integer
---@param r1 integer
---@param r2 integer
---@param c1 integer
---@param c2 integer
---@return boolean
local function overlapped_by_float(owner_win, owner_zindex, r1, r2, c1, c2)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if win ~= owner_win and vim.api.nvim_win_is_valid(win) then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative ~= "" and not cfg.hide then
        local rect = float_outer_rect(win)
        if rect and rect.zindex >= owner_zindex then
          if r1 <= rect.bottom and r2 >= rect.top and c1 <= rect.right and c2 >= rect.left then
            return true
          end
        end
      end
    end
  end
  return false
end

--- Delete the terminal placement for `entry`, keeping its buffer metadata and extmark untouched.
---@param entry VimImgEntry
local function hide_placement(entry)
  if entry.placement_id then
    pcall(vim.ui.img.del, entry.placement_id)
    entry.placement_id = nil
    entry.placed_rect = nil
  end
end

--- Remove the virtual-line extmark for `entry`.
---@param entry VimImgEntry
local function clear_extmark(entry)
  if entry.extmark_id and vim.api.nvim_buf_is_valid(entry.buf) then
    pcall(vim.api.nvim_buf_del_extmark, entry.buf, NS, entry.extmark_id)
  end
  entry.extmark_id = nil
  entry.reserved_rows = nil
  entry.indicator_text = nil
end

--- Create or update the virtual-line padding extmark reserving `rows` lines below `entry.y`.
---@param entry VimImgEntry
---@param rows integer
---@param indicator string? Optional dimmed status text placed on the first virtual line
local function sync_extmark(entry, rows, indicator)
  if not entry.with_virtual_padding or not vim.api.nvim_buf_is_valid(entry.buf) then return end
  rows = math.max(1, rows)
  if entry.extmark_id and entry.reserved_rows == rows and entry.indicator_text == indicator then
    return
  end
  local line_count = vim.api.nvim_buf_line_count(entry.buf)
  local row = math.max(0, math.min(entry.y, math.max(0, line_count - 1)))
  local virt_lines = {}
  for i = 1, rows do
    if i == 1 and indicator then
      virt_lines[i] = { { indicator, "Comment" } }
    else
      virt_lines[i] = { { " ", "" } }
    end
  end
  local opts = {
    virt_lines = virt_lines,
    strict = false,
  }
  if entry.extmark_id then opts.id = entry.extmark_id end
  local ok, id = pcall(vim.api.nvim_buf_set_extmark, entry.buf, NS, row, 0, opts)
  if ok then
    entry.extmark_id = id
    entry.reserved_rows = rows
    entry.indicator_text = indicator
  end
end

--- Count virtual lines on 0-based `row` placed before/after `(NS, my_id)` according to Neovim's
--- `(ns_id, extmark_id)` rendering order.
---@param buf integer
---@param row integer
---@param my_id integer?
---@return integer before_below
---@return integer after_below
local function sibling_virt_lines(buf, row, my_id)
  local before, after = 0, 0
  local marks = vim.api.nvim_buf_get_extmarks(buf, -1, { row, 0 }, { row, -1 }, { details = true })
  for _, m in ipairs(marks) do
    local id, d = m[1], m[4]
    if d and d.virt_lines and not d.virt_lines_above then
      local n = #d.virt_lines
      if d.ns_id < NS or (d.ns_id == NS and my_id and id < my_id) then
        before = before + n
      elseif d.ns_id > NS or (d.ns_id == NS and my_id and id > my_id) then
        after = after + n
      end
    end
  end
  return before, after
end

--- Count `virt_lines_above` extmark lines attached to 0-based `row`.
---@param buf integer
---@param row integer
---@return integer
local function above_virt_lines(buf, row)
  local total = 0
  local marks = vim.api.nvim_buf_get_extmarks(buf, -1, { row, 0 }, { row, -1 }, { details = true })
  for _, m in ipairs(marks) do
    local d = m[4]
    if d and d.virt_lines and d.virt_lines_above then total = total + #d.virt_lines end
  end
  return total
end

--- Find the best visible window in the current tabpage displaying `entry`.
---@param entry VimImgEntry
---@return integer?
local function resolve_win(entry)
  local cur_tab = vim.api.nvim_get_current_tabpage()
  if entry.win and vim.api.nvim_win_is_valid(entry.win) then
    if vim.api.nvim_win_get_tabpage(entry.win) == cur_tab and vim.api.nvim_win_get_buf(entry.win) == entry.buf then
      return entry.win
    end
    return nil
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(cur_tab)) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == entry.buf then
      return win
    end
  end
  return nil
end

--- Compute the target `(width, height)` in cells for `entry` inside `wrect`.
---@param entry VimImgEntry
---@param wrect { width: integer, height: integer }
---@return integer width
---@return integer height
local function compute_target_size(entry, wrect)
  local max_w = math.max(1, math.floor(wrect.width * (entry.max_width_pct / 100)))
  local max_h = math.max(1, math.floor(wrect.height * (entry.max_height_pct / 100)))
  if entry.max_width then max_w = math.min(max_w, entry.max_width) end
  if entry.max_height then max_h = math.min(max_h, entry.max_height) end
  if entry.desired_w then max_w = math.min(max_w, entry.desired_w) end
  if entry.desired_h then max_h = math.min(max_h, entry.desired_h) end
  -- Never allow a single image to exceed its window's content area.
  max_w = math.min(max_w, wrect.width)
  max_h = math.min(max_h, wrect.height)
  return fit_cells(entry.px_w, entry.px_h, max_w, max_h)
end

--- Compute the 1-indexed screen top-left `(row, col)` where `entry` should be placed in `win`, or
--- nil if its anchor is completely out of view.
---@param entry VimImgEntry
---@param win integer
---@param wrect { top: integer, bottom: integer, left: integer, right: integer }
---@param height integer
---@return integer? img_top
---@return integer? img_left
local function compute_screen_origin(entry, win, wrect, height)
  local img_left = wrect.left + entry.x
  if entry.owner == "viewer" then
    return wrect.top, img_left
  end

  local line_count = vim.api.nvim_buf_line_count(entry.buf)
  local row0 = math.max(0, math.min(entry.y, math.max(0, line_count - 1)))
  local lnum = row0 + 1
  local sp = vim.fn.screenpos(win, lnum, 1)

  if sp.row > 0 then
    if not entry.with_virtual_padding then
      return sp.row, img_left
    end
    local th = vim.api.nvim_win_text_height(win, { start_row = row0, end_row = row0 })
    local before = sibling_virt_lines(entry.buf, row0, entry.extmark_id)
    return sp.row + (th.all or 1) + before, img_left
  end

  -- Anchor line scrolled off the top: check whether the following buffer line is on screen (meaning
  -- our virtual lines below `row0` may still be partially or fully in view).
  if entry.with_virtual_padding and lnum < line_count then
    local next_sp = vim.fn.screenpos(win, lnum + 1, 1)
    if next_sp.row > 0 then
      local _, after = sibling_virt_lines(entry.buf, row0, entry.extmark_id)
      local next_above = above_virt_lines(entry.buf, row0 + 1)
      local img_bottom = next_sp.row - 1 - next_above - after
      return img_bottom - height + 1, img_left
    end
  end

  return nil, nil
end

--- Render or hide a single image entry according to its current window, scroll, and overlap state.
---@param entry VimImgEntry
local function sync_entry(entry)
  if not entry.active or not vim.api.nvim_buf_is_valid(entry.buf) then
    hide_placement(entry)
    return
  end

  local win = resolve_win(entry)
  if not win then
    hide_placement(entry)
    return
  end

  local wrect = win_content_rect(win)
  if not wrect then
    hide_placement(entry)
    return
  end

  local label = vim.fs.basename(entry.path)
  if not entry.png_bytes then
    hide_placement(entry)
    sync_extmark(entry, 1, (" [image unavailable: %s (%s)]"):format(label, entry.load_err or "load error"))
    return
  end

  local width, height = compute_target_size(entry, wrect)
  -- Reserve virtual lines before computing screen origin so screenpos sees the reserved height.
  sync_extmark(entry, height, nil)

  local img_top, img_left = compute_screen_origin(entry, win, wrect, height)
  if not img_top or not img_left then
    hide_placement(entry)
    return
  end

  local img_bottom = img_top + height - 1
  local img_right = img_left + width - 1

  -- Completely outside the window's content area: hide cleanly.
  if img_bottom < wrect.top or img_top > wrect.bottom or img_right < wrect.left or img_left > wrect.right then
    hide_placement(entry)
    return
  end

  -- Partly clipped by any window edge (top/winbar, bottom/statusline, left gutter, right split):
  -- `vim.ui.img` cannot crop source rectangles, so hide the placement explicitly rather than
  -- drawing outside the window or over the statusline, and show a dimmed indicator instead.
  local clipped = img_top < wrect.top or img_bottom > wrect.bottom or img_left < wrect.left or img_right > wrect.right
  if clipped then
    hide_placement(entry)
    sync_extmark(entry, height, (" [image: %s (scroll to fit fully in window)]"):format(label))
    return
  end

  -- Hide when a higher-zindex floating window (fzf-lua, terminal, popup) covers this area.
  local zindex = wrect.zindex
  if overlapped_by_float(win, zindex, img_top, img_bottom, img_left, img_right) then
    hide_placement(entry)
    return
  end

  if not is_supported() then
    hide_placement(entry)
    return
  end

  local target = { row = img_top, col = img_left, width = width, height = height, zindex = zindex }
  if entry.placement_id then
    local prev = entry.placed_rect
    if prev and prev.row == target.row and prev.col == target.col and prev.width == target.width
      and prev.height == target.height and prev.zindex == target.zindex then
      return
    end
    local ok = pcall(vim.ui.img.set, entry.placement_id, target)
    if ok then
      entry.placed_rect = target
      return
    end
    entry.placement_id = nil
  end

  local ok, placement_id = pcall(vim.ui.img.set, entry.png_bytes, target)
  if ok and placement_id then
    entry.placement_id = placement_id
    entry.placed_rect = target
  end
end

--- Recompute and update every tracked image entry in a single pass.
function M.refresh()
  refresh_pending = false
  for id, entry in pairs(entries) do
    if not vim.api.nvim_buf_is_valid(entry.buf) then
      hide_placement(entry)
      entries[id] = nil
    else
      sync_entry(entry)
    end
  end
end

--- Coalesce rapid scroll/window/resize bursts into one refresh on the next event-loop turn.
local function schedule_refresh()
  if refresh_pending then return end
  refresh_pending = true
  vim.schedule(M.refresh)
end

--- Register global tracking autocmds lazily on first image creation.
local function ensure_autocmds()
  if autocmds_registered then return end
  autocmds_registered = true
  local group = vim.api.nvim_create_augroup("VimImgTracking", { clear = true })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      cached_term_size = query_term_size()
      schedule_refresh()
    end,
  })
  vim.api.nvim_create_autocmd({
    "WinScrolled", "WinResized", "WinEnter", "WinLeave", "WinNew", "WinClosed",
    "BufWinEnter", "BufWinLeave", "BufEnter", "TabEnter",
  }, {
    group = group,
    callback = schedule_refresh,
  })
  vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
    group = group,
    callback = function(args)
      for id, entry in pairs(entries) do
        if entry.buf == args.buf then
          hide_placement(entry)
          clear_extmark(entry)
          entries[id] = nil
        end
      end
      md_buf_ids[args.buf] = nil
    end,
  })
end

--- Register an image from disk and load/convert its PNG bytes and pixel size.
---@param path string
---@param opts? table
---@return string id
function M.from_file(path, opts)
  opts = opts or {}
  ensure_autocmds()
  local id = (opts.id and opts.id ~= vim.NIL) and tostring(opts.id) or path
  local existing = entries[id]
  if existing then
    hide_placement(existing)
    clear_extmark(existing)
  end

  local win = opts.window
  if win == vim.NIL then win = nil end
  local buf = opts.buffer or vim.api.nvim_get_current_buf()
  local png_bytes, px_w, px_h, err = load_png(path)

  entries[id] = {
    id = id,
    path = path,
    owner = opts.owner or "molten",
    buf = buf,
    win = win,
    x = opts.x or 0,
    y = opts.y or 0,
    with_virtual_padding = opts.with_virtual_padding == true,
    max_width = opts.max_width or DEFAULT_OPTS.max_width,
    max_height = opts.max_height or DEFAULT_OPTS.max_height,
    max_width_pct = opts.max_width_window_percentage or DEFAULT_OPTS.max_width_window_percentage,
    max_height_pct = opts.max_height_window_percentage or DEFAULT_OPTS.max_height_window_percentage,
    png_bytes = png_bytes,
    px_w = px_w,
    px_h = px_h,
    load_err = err,
    active = false,
  }
  return id
end

--- Return the display size of `id` in terminal cells, matching Molten's `image_size()` contract.
---@param id string
---@return { width: integer, height: integer }
function M.image_size(id)
  local entry = entries[id]
  if not entry or entry.px_w <= 0 or entry.px_h <= 0 then
    return { width = 0, height = 0 }
  end
  local ts = M.get_term_size()
  local max_w = entry.max_width or math.huge
  local max_h = entry.max_height or math.huge
  local win = resolve_win(entry)
  local wrect = win and win_content_rect(win) or nil
  if wrect then
    max_w = math.min(max_w, math.max(1, math.floor(wrect.width * (entry.max_width_pct / 100))))
    max_h = math.min(max_h, math.max(1, math.floor(wrect.height * (entry.max_height_pct / 100))))
  else
    max_w = math.min(max_w, math.max(1, math.floor(ts.screen_cols * (entry.max_width_pct / 100))))
    max_h = math.min(max_h, math.max(1, math.floor(ts.screen_rows * (entry.max_height_pct / 100))))
  end
  local w, h = fit_cells(entry.px_w, entry.px_h, max_w, max_h)
  return { width = w, height = h }
end

--- Render `id`, optionally updating its desired cell geometry or coordinates.
---@param id string
---@param geometry? { width?: integer, height?: integer, x?: integer, y?: integer }
function M.render(id, geometry)
  local entry = entries[id]
  if not entry then return end
  if geometry then
    if geometry.width and geometry.width ~= vim.NIL then entry.desired_w = geometry.width end
    if geometry.height and geometry.height ~= vim.NIL then entry.desired_h = geometry.height end
    if geometry.x and geometry.x ~= vim.NIL then entry.x = geometry.x end
    if geometry.y and geometry.y ~= vim.NIL then entry.y = geometry.y end
  end
  entry.active = true
  sync_entry(entry)
end

--- Move `id` to a new buffer anchor `(x, y)` and re-render if active.
---@param id string
---@param x integer
---@param y integer
function M.move(id, x, y)
  local entry = entries[id]
  if not entry then return end
  entry.x = x
  entry.y = y
  if entry.active then sync_entry(entry) end
end

--- Hide `id` and remove its virtual-line extmark.
---@param id string
function M.clear(id)
  local entry = entries[id]
  if not entry then return end
  entry.active = false
  hide_placement(entry)
  clear_extmark(entry)
end

--- Clear every image belonging to `owner` (or all images if `owner` is nil).
---@param owner? string
function M.clear_all(owner)
  for _, entry in pairs(entries) do
    if not owner or entry.owner == owner then
      entry.active = false
      hide_placement(entry)
      clear_extmark(entry)
    end
  end
end

--- Return internal entry state (for diagnostics and tests).
---@param id? string
---@return table
function M._get(id)
  return id and entries[id] or entries
end

-- =========================================================================
-- Standalone image buffer viewer (*.png, *.jpg, ..., *.svg)
-- =========================================================================

--- Open an image file directly as a read-only viewer buffer.
---@param buf integer
---@param path string
function M.open_image_buffer(buf, path)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "image_nvim"

  vim.keymap.set("n", "q", "<cmd>bdelete!<CR>", { buf = buf, silent = true, desc = "Close Image" })
  vim.keymap.set("n", "o", function()
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= "" then
      local _, err = vim.ui.open(name)
      if err then vim.notify("Could not open " .. name .. ": " .. err, vim.log.levels.ERROR) end
    end
  end, { buf = buf, silent = true, desc = "Open in OS Viewer" })

  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_is_valid(win) then
      vim.wo[win].number = false
      vim.wo[win].relativenumber = false
      vim.wo[win].signcolumn = "no"
      vim.wo[win].cursorline = false
      vim.wo[win].wrap = false
    end
  end

  local id = "viewer:" .. buf
  M.from_file(path, {
    id = id,
    owner = "viewer",
    buffer = buf,
    with_virtual_padding = false,
    x = 0,
    y = 0,
  })
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(buf) then M.render(id) end
  end)
end

-- =========================================================================
-- Local Markdown inline image support
-- =========================================================================

--- Refresh local Markdown images (`![alt](path)`) in `buf`, skipping fenced code blocks and remote
--- URLs. Reuses existing decoded/uploaded placements when an image's path and file mtime/size are
--- unchanged, only moving its anchor when lines shifted above it.
---@param buf integer
function M.refresh_markdown(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= "markdown" then return end

  local buf_name = vim.api.nvim_buf_get_name(buf)
  local base_dir = buf_name ~= "" and vim.fs.dirname(buf_name) or vim.fn.getcwd()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local in_fence = false
  local desired = {} ---@type { row: integer, path: string, stamp: string }[]

  for i, line in ipairs(lines) do
    if line:match("^%s*```") or line:match("^%s*~~~") then
      in_fence = not in_fence
    elseif not in_fence and line:find("![", 1, true) then
      for target in line:gmatch("!%[[^%]]*%]%(<?([^%)>%s]+)>?[^%)]*%)") do
        if not target:match("^%a[%w+.-]*://") then
          local resolved = vim.startswith(target, "/") and target or vim.fs.joinpath(base_dir, target)
          resolved = vim.fs.normalize(resolved)
          local ext = (resolved:match("%.([^./]+)$") or ""):lower()
          local stat = IMAGE_EXTS[ext] and vim.uv.fs_stat(resolved) or nil
          if stat then
            local stamp = ("%d.%d:%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
            desired[#desired + 1] = { row = i - 1, path = resolved, stamp = stamp }
          end
        end
      end
    end
  end

  -- Fast path: nothing in the buffer and nothing tracked.
  local prev_ids = md_buf_ids[buf]
  if #desired == 0 then
    if prev_ids then
      for _, id in ipairs(prev_ids) do
        M.clear(id)
        entries[id] = nil
      end
      md_buf_ids[buf] = nil
    end
    return
  end

  -- Index previously loaded entries by path + file stamp so unchanged images are never re-read
  -- from disk or re-converted when edits happen elsewhere in the document.
  local reusable = {} ---@type table<string, VimImgEntry[]>
  if prev_ids then
    for _, id in ipairs(prev_ids) do
      local entry = entries[id]
      if entry and entry._md_stamp then
        local key = entry.path .. "\0" .. entry._md_stamp
        reusable[key] = reusable[key] or {}
        table.insert(reusable[key], entry)
      elseif entry then
        M.clear(id)
        entries[id] = nil
      end
    end
  end

  local next_ids = {}
  local kept = {} ---@type table<string, true>
  for idx, item in ipairs(desired) do
    local key = item.path .. "\0" .. item.stamp
    local bucket = reusable[key]
    local entry = bucket and table.remove(bucket, 1) or nil
    if entry then
      kept[entry.id] = true
      if entry.y ~= item.row then
        clear_extmark(entry)
        entry.y = item.row
      end
      entry.active = true
      sync_entry(entry)
      next_ids[#next_ids + 1] = entry.id
    else
      local id = ("md:%d:%d:%d:%s"):format(buf, item.row, idx, item.path)
      while entries[id] do id = id .. "_" end
      M.from_file(item.path, {
        id = id,
        owner = "markdown",
        buffer = buf,
        with_virtual_padding = true,
        x = 0,
        y = item.row,
      })
      entries[id]._md_stamp = item.stamp
      M.render(id)
      kept[id] = true
      next_ids[#next_ids + 1] = id
    end
  end

  -- Drop any previous entries that are no longer referenced or whose file changed on disk.
  if prev_ids then
    for _, id in ipairs(prev_ids) do
      if not kept[id] then
        M.clear(id)
        entries[id] = nil
      end
    end
  end

  md_buf_ids[buf] = #next_ids > 0 and next_ids or nil
end

return M
