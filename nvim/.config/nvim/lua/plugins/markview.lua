return {
    "OXY2DEV/markview.nvim",
    ft = { "markdown", "quarto", "rmd", "typst", "asciidoc", "AgenticChat" },
    config = function(_, opts)
        require("markview").setup(opts)
        -- Disabled: suspected trigger of nvim 0.13.0 SIGSEGV in decor_virt_lines
        -- (conceal_lines + virt_lines while Agentic auto-scrolls). Re-enable once fixed.
        -- require("user.wide-tables").setup()
        local state = require("markview.state")
        local actions = require("markview.actions")
        vim.api.nvim_create_autocmd("WinResized", {
            group = vim.api.nvim_create_augroup("AgenticMarkdownResize", { clear = true }),
            desc = "Re-render Agentic Markdown when the chat window changes width",
            callback = function()
                if not state.enabled() or not actions.in_preview_mode() then return end
                local rendered = {}
                for _, win in ipairs(vim.v.event.windows or {}) do
                    if vim.api.nvim_win_is_valid(win) then
                        local buf = vim.api.nvim_win_get_buf(win)
                        if vim.bo[buf].filetype == "AgenticChat" and state.buf_attached(buf) and not rendered[buf] then
                            rendered[buf] = true
                            actions.render(buf)
                        end
                    end
                end
            end,
        })
    end,
    opts = {
        preview = {
            filetypes = { "markdown", "quarto", "rmd", "typst", "asciidoc" },
            condition = function(buf)
                -- Agentic chat uses a scratch buffer.
                if vim.bo[buf].filetype == "AgenticChat" then
                    return true
                end
            end,
        },
    },
}
