-- Review an agent's changes and send the comments to the chat (SPEC 5.2).
-- codediff.nvim shows the diff, review.nvim adds line comments on top of it.

-- Closing the review puts its comments into the prompt of the current Agentic chat, in the
-- editor tab (Agentic would move the chat into the review tab otherwise). Nothing is submitted.
local function send_to_chat(markdown)
    vim.schedule(function()
        if require("codediff").get_session(vim.api.nvim_get_current_tabpage()) then return end
        require("agentic").open({ auto_add_to_context = false })
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.bo[buf].filetype == "AgenticInput" then
                local lines = vim.split(markdown, "\n")
                local last = vim.api.nvim_buf_get_lines(buf, -2, -1, false)[1]
                local start = (vim.api.nvim_buf_line_count(buf) == 1 and last == "") and 0 or -1
                vim.api.nvim_buf_set_lines(buf, start, -1, false, lines)
                vim.api.nvim_set_current_win(win)
                vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
                return
            end
        end
        vim.notify("Review comments not sent: no Agentic prompt found", vim.log.levels.WARN)
    end)
end

return {
    {
        "esmuellert/codediff.nvim",
        lazy = true,
        -- Builds the diff library from source instead of downloading a prebuilt one.
        build = "./build.sh",
        init = function()
            -- No downloaded file watcher binary; codediff polls for changes instead.
            vim.env.CODEDIFF_WATCHER_NO_AUTO_INSTALL = "1"
        end,
        -- File icons come from mini.icons through its nvim-web-devicons mock (plugins/which-key.lua).
        dependencies = { "nvim-mini/mini.icons" },
        opts = {
            explorer = {
                view_mode = "tree",
                width = 50,
                line_stats = { enabled = true, count_untracked = true },
                formatters = {
                    -- The built-in section header, `Changes (3 +5 -1)` without the "·" separator.
                    group = function(ctx)
                        local layout = require("codediff.ui.explorer.formatters").group(ctx)
                        for _, region in ipairs(layout.left) do
                            for _, segment in ipairs(region.segments) do
                                if segment.text == " · " then segment.text = " " end
                            end
                        end
                        return layout
                    end,
                },
            },
        },
    },
    {
        "georgeguimaraes/review.nvim",
        cmd = "Review",
        dependencies = { "esmuellert/codediff.nvim", "MunifTanjim/nui.nvim" },
        keys = {
            { "<leader>tr", "<cmd>Review<cr>", desc = "Review uncommitted changes" },
            { "<leader>tR", "<cmd>Review commits<cr>", desc = "Review commits" },
        },
        opts = {
            keymaps = {
                -- Its preview split closes only with q; closing the review sends the comments instead.
                export_clipboard = false,
            },
            export = {
                clipboard = false,
                on_export = send_to_chat,
            },
        },
        config = function(_, opts)
            require("review").setup(opts)
            -- Esc and q close the review from every pane, the file list included, and send it.
            vim.api.nvim_create_autocmd("User", {
                group = vim.api.nvim_create_augroup("UserReviewClose", { clear = true }),
                pattern = "CodeDiffOpen",
                callback = function(event)
                    local close = function() require("review").close() end
                    for _, key in ipairs({ "<Esc>", "q" }) do
                        require("codediff").set_keymap(event.data.tabpage, "n", key, close, { desc = "Close review and send comments" })
                    end
                end,
            })
        end,
    },
}
