return {
    {
        "nvim-mini/mini.pairs",
        event = "InsertEnter",
        opts = {},
        config = function(_, opts)
            require("mini.pairs").setup(opts)
            local function markdown_pair(buf)
                vim.keymap.set("i", "*", function()
                    local line = vim.api.nvim_get_current_line()
                    local col = vim.api.nvim_win_get_cursor(0)[2]
                    local keys = "*"
                    if line:sub(col + 1, col + 1) == "*" then
                        keys = "<C-g>U<Right>"
                    elseif col > 0 and line:sub(col, col) == "*"
                        and (col == 1 or line:sub(col - 1, col - 1) ~= "*") then
                        keys = "***<C-g>U<Left><C-g>U<Left>"
                    end
                    vim.api.nvim_feedkeys(vim.keycode(keys), "in", false)
                end, { buffer = buf, desc = "Pair Markdown bold delimiters" })
            end
            vim.api.nvim_create_autocmd("FileType", {
                pattern = "markdown",
                callback = function(event) markdown_pair(event.buf) end,
            })
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
                    markdown_pair(buf)
                end
            end
        end,
    },
    {
        "folke/todo-comments.nvim",
        event = { "BufReadPost", "BufNewFile" },
        dependencies = { "nvim-lua/plenary.nvim" },
        opts = { highlight = { pattern = [[.*<(KEYWORDS)>\s*:?]] } },
    },
    {
        "nvim-lualine/lualine.nvim",
        event = "VeryLazy",
        opts = function()
            return {
                options = { theme = "catppuccin-nvim", icons_enabled = false },
                sections = {
                    lualine_b = { "branch", "diff", "diagnostics" },
                    lualine_c = {
                        "filename",
                        -- Click for the full project info (also <leader>ci).
                        { require("user.build-status").status, on_click = function() require("user.build-status").show() end },
                    },
                    lualine_x = {
                        -- Click for every window, reset times and pace.
                        { require("user.ai-quota").status, on_click = function() require("user.ai-quota").show() end },
                        "encoding", "fileformat", "filetype",
                    },
                },
            }
        end,
    },
}
