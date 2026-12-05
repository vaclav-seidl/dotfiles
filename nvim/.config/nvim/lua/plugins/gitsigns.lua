-- Git changes in the gutter, and hunk actions in place (SPEC 4.2). Colors come from
-- catppuccin's gitsigns integration: added green, changed blue, deleted red.
return {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPost", "BufNewFile" },
    opts = {
        on_attach = function(buf)
            local gs = require("gitsigns")
            local function map(mode, key, action, desc)
                vim.keymap.set(mode, key, action, { buffer = buf, desc = desc })
            end
            local function lines() return { vim.fn.line("."), vim.fn.line("v") } end
            map("n", "]h", function() gs.nav_hunk("next") end, "Next Git hunk")
            map("n", "[h", function() gs.nav_hunk("prev") end, "Previous Git hunk")
            map("n", "<leader>ga", gs.stage_hunk, "Stage or unstage hunk")
            map("x", "<leader>ga", function() gs.stage_hunk(lines()) end, "Stage or unstage lines")
            map("n", "<leader>gx", gs.reset_hunk, "Revert hunk")
            map("x", "<leader>gx", function() gs.reset_hunk(lines()) end, "Revert lines")
            map("n", "<leader>gh", gs.preview_hunk_inline, "Preview hunk")
        end,
    },
    config = function(_, opts)
        require("gitsigns").setup(opts)
        Snacks.toggle.new({
            id = "git_signs",
            name = "Git Signs",
            get = function() return require("gitsigns.config").config.signcolumn end,
            set = function(state) require("gitsigns").toggle_signs(state) end,
        }):map("<leader>ug")
    end,
}
