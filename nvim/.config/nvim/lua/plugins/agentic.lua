return {
    "carlos-algms/agentic.nvim",
    lazy = true,
    init = function()
        -- <CR> submits the prompt, so Shift+Enter inserts a new line.
        vim.api.nvim_create_autocmd("FileType", {
            group = vim.api.nvim_create_augroup("AgenticPromptNewline", { clear = true }),
            pattern = "AgenticInput",
            callback = function(args)
                vim.keymap.set("i", "<S-CR>", "<CR>", { buffer = args.buf, desc = "Agentic: New line" })
            end,
        })
    end,
    keys = {
        { "<leader>al", function()
            require("agentic").rotate_layout({ "right", "bottom" })
        end, desc = "Switch chat between sidebar and wide layout" },
        { "<leader>as", function() require("agentic").add_selection_or_file_to_context() end,
            mode = { "n", "x" }, desc = "Add selection or file to chat" },
        { "<leader>ad", function() require("agentic").add_current_line_diagnostics() end, desc = "Add line diagnostics to chat" },
        { "<leader>aD", function() require("agentic").add_buffer_diagnostics() end, desc = "Add buffer diagnostics to chat" },
        { "<leader>an", function() require("agentic").new_session() end, desc = "New chat session" },
        { "<leader>aS", function() require("agentic").select_session() end, desc = "Select chat session" },
        { "<leader>ar", function() require("agentic").restore_session() end, desc = "Restore chat session" },
        { "<leader>ak", function() require("agentic").stop_generation() end, desc = "Stop generating" },
    },
    opts = {
        provider = "codex-acp",
        windows = { position = "right" },
        headers = {
            input = function(parts)
                local header = { parts.title, "options: " .. (vim.g.maplocalleader or "\\") .. "o" }
                header[#header + 1] = parts.context
                header[#header + 1] = parts.suffix
                return table.concat(header, " | ")
            end,
        },
        keymaps = {
            prompt = {
                -- Replaces the default <CR> (normal) + <C-s> submit keys.
                submit = {
                    { "<CR>", mode = { "n", "i" } },
                },
                paste_image = {
                    { "<leader>ai", mode = { "n" } },
                    { "<localLeader>p", mode = { "n" } },
                    { "<C-v>", mode = { "i" } },
                },
            },
        },
    },
}
