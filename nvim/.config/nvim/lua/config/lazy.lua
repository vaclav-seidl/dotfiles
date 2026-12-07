-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json"
  local revision = vim.json.decode(table.concat(vim.fn.readfile(lockfile), "\n"))["lazy.nvim"].commit
  local staging = lazypath .. ".bootstrap-" .. vim.uv.os_getpid()
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--no-checkout", lazyrepo, staging })
  if vim.v.shell_error == 0 then
    out = vim.fn.system({ "git", "-C", staging, "checkout", "--detach", revision })
    if vim.v.shell_error == 0 then
      local renamed, error_message = vim.uv.fs_rename(staging, lazypath)
      out = renamed and "" or error_message
    end
  end
  if vim.uv.fs_stat(staging) then
    vim.fn.delete(staging, "rf")
  end
  if not vim.uv.fs_stat(lazypath) then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Make sure to setup `mapleader` and `maplocalleader` before
-- loading lazy.nvim so that mappings are correct.
-- This is also a good place to setup other settings (vim.opt)
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- Setup lazy.nvim
require("lazy").setup({
  spec = {
    -- import your plugins
    { import = "plugins" },
  },
  -- Configure any other settings here. See the documentation for more details.
  -- colorscheme that will be used when installing plugins.
  install = { colorscheme = { "habamax" } },
  -- automatically check for plugin updates
  checker = { enabled = false },
  -- No plugin needs luarocks.
  rocks = { enabled = false },
})

