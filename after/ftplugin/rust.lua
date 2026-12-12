-- Rust buffer options, applied after the runtime's ftplugin and indent scripts.
-- Their 'cindent' makes Enter and `o` carry a comment that trails code onto the next line, which
-- then starts with `//` under the old one. The `/` flag limits that to lines that start with `//`,
-- so full-line and doc comments still continue, and the line after code gets its normal indent.
vim.opt_local.formatoptions:append("/")
