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
    -- <leader>aa lives in init.lua (next to the other global agentic
    -- shortcuts); lazy.nvim's require hook lazy-loads the plugin on first press.
    keys = {
        { "<leader>an", function() require("agentic").new_session() end, desc = "New chat session" },
        { "<leader>aS", function() require("agentic").select_session() end, desc = "Select chat session" },
        { "<leader>ar", function() require("agentic").restore_session() end, desc = "Restore chat session" },
        { "<leader>ak", function() require("agentic").stop_generation() end, desc = "Stop generating" },
        { "<leader>ap", function() 
            require("agentic.provider_switcher").switch() 
        end, desc = "Switch provider" },
        { "<leader>am", function()
            local session = require("agentic.session_registry").current()
            if not session or not session.config_options then
                vim.notify("No active chat session to switch the model on", vim.log.levels.WARN)
                return
            end
            session.config_options:_show_model_selector()
        end, desc = "Switch model" },
        { "<leader>ao", function()
            local session = require("agentic.session_registry").current()
            if not session or not session.config_options then
                vim.notify("No active chat session to open options for", vim.log.levels.WARN)
                return
            end
            session.config_options:_show_options_modal()
        end, desc = "Open chat options" },
        { "<leader>ae", function()
            local session = require("agentic.session_registry").current()
            if not session or not session.config_options then
                vim.notify("No active chat session to change the thought level on", vim.log.levels.WARN)
                return
            end
            session.config_options:_show_thought_level_selector()
        end, desc = "Set thought level" },
    },
    -- The provider and model of the last prompt override the defaults below.
    config = function(_, opts)
        require("agentic").setup(require("user.agentic-last").apply(opts))
    end,
    opts = {
        provider = "opencode-acp",
        hooks = {
            on_prompt_submit = function(data) require("user.agentic-last").save(data) end,
        },
        windows = { position = "right" },
        acp_providers = {
            ["claude-agent-acp"] = {
                command = "claude-agent-acp"
            },
            ["codex-acp"] = {
                command = "codex-acp"
            },
            ["opencode-acp"] = {
                command = "opencode",
                args = { "acp" }
            }
        },
        headers = {
            input = function(parts)
                local leader = (vim.g.mapleader or " ")
                local header = { parts.title, "options: " .. leader .. "ao  " .. leader .. "ae" }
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
