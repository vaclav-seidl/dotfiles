return {
  "folke/which-key.nvim",
  event = "VeryLazy",
  dependencies = { { "nvim-mini/mini.icons", opts = {} } },
  config = function(_, opts)
    require("which-key").setup(opts)
    -- Nerd Font icons crowd the label, and which-key trims trailing spaces and has
    -- no option for the gap; a no-break space survives the trim.
    local icons = require("which-key.icons")
    local get = icons.get
    icons.get = function(...)
      local icon, hl = get(...)
      return icon and vim.trim(icon) .. "\u{a0}", hl
    end
  end,
  opts = {
    -- your configuration comes here
    -- or leave it empty to use the default settings
    -- refer to the configuration section below
  },
  keys = {
    {
      "<leader>?",
      function()
        require("which-key").show({
		global = false, 
		loop = true,
	})
      end,
      desc = "Whick key",
    },
  },
}
