-- Local Molten image provider adapter backed by Neovim 0.13's `vim.ui.img` (lua/vim_img.lua).
--
-- Shadows molten-nvim's bundled `load_image_nvim.lua` through Neovim's runtimepath order without
-- editing any plugin files, supplying the `image_api` methods Molten's Python remote plugin calls
-- when `vim.g.molten_image_provider = "image.nvim"`.

local vim_img = require("vim_img")

local image_api = {}

---@param path string
---@param opts? table
---@return string identifier
function image_api.from_file(path, opts)
  opts = opts or {}
  opts.owner = "molten"
  return vim_img.from_file(path, opts)
end

---@param identifier string
---@param geometry? table
function image_api.render(identifier, geometry)
  vim_img.render(identifier, geometry)
end

---@param identifier string
function image_api.clear(identifier)
  vim_img.clear(identifier)
end

function image_api.clear_all()
  vim_img.clear_all("molten")
end

---@param identifier string
---@param x integer
---@param y integer
function image_api.move(identifier, x, y)
  vim_img.move(identifier, x, y)
end

---@param identifier string
---@return { width: integer, height: integer }
function image_api.image_size(identifier)
  return vim_img.image_size(identifier)
end

return { image_api = image_api }
