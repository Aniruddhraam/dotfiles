-- Python buffer options: Black-style 4-space indentation using spaces, never tabs.
-- Hanging-indent rules live in `vim.g.python_indent` in init.lua, and after/indent/python.lua
-- applies them.
vim.bo.expandtab = true
vim.bo.shiftwidth = 4
vim.bo.tabstop = 4
vim.bo.softtabstop = 4
-- 'smarttab' is a global option, so it uses vim.o rather than vim.bo.
vim.o.smarttab = true
-- Let `gq` format through conform without loading it until formatting is invoked.
vim.bo.formatexpr = function()
  return require("conform").formatexpr()
end
