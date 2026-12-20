-- Language tooling, collected from the project modes (lua/user/modes/<id>.lua: lsp, mason,
-- mason_registries, parsers, filetypes, filetype, formatters) plus the editor's own languages below.
-- Servers are enabled everywhere, not only in their mode's projects.

-- Editor languages, not project modes: this configuration's Lua, and Markdown documents.
local editor = {
    lsp = {
        lua_ls = {
            mason = "lua-language-server",
            config = { settings = { Lua = { runtime = { version = "LuaJIT" }, hint = { enable = true } } } },
        },
    },
    mason = { "tree-sitter-cli", "prettier" },
    formatters = { markdown = { "prettier" } }, -- conform.nvim formatters by filetype
    parsers = { "regex" }, -- Snacks picker highlights regex patterns
    filetypes = { "lua", "markdown" },
}

local servers, tools, parsers, filetypes = {}, {}, {}, {}
local registries, plugins, filetype_rules = { "github:mason-org/mason-registry" }, {}, {}
local formatters = {}
for _, source in ipairs(vim.list_extend({ editor }, require("user.project-mode").all())) do
    for name, server in pairs(source.lsp or {}) do
        servers[name] = server
        if server.mason then tools[#tools + 1] = server.mason end
        if server.plugin then plugins[#plugins + 1] = server.plugin end
    end
    vim.list_extend(tools, source.mason or {})
    vim.list_extend(parsers, source.parsers or {})
    vim.list_extend(filetypes, source.filetypes or {})
    vim.list_extend(registries, source.mason_registries or {})
    if source.filetype then filetype_rules[#filetype_rules + 1] = source.filetype end
    for filetype, names in pairs(source.formatters or {}) do formatters[filetype] = names end
end
-- Modes may share a tool (codelldb); keep each once.
local function unique(list)
    table.sort(list)
    return vim.fn.uniq(list)
end
tools, parsers, filetypes = unique(tools), unique(parsers), unique(filetypes)

return {
    {
        "mason-org/mason.nvim",
        cmd = { "Mason", "MasonInstall", "MasonUpdate" },
        opts = { registries = registries },
    },
    {
        "WhoIsSethDaniel/mason-tool-installer.nvim",
        cmd = { "MasonToolsInstall", "MasonToolsInstallSync", "MasonToolsUpdate", "MasonToolsUpdateSync" },
        dependencies = { "mason.nvim" },
        opts = { ensure_installed = tools, run_on_start = false },
    },
    {
        "nvim-treesitter/nvim-treesitter",
        cmd = { "TSInstall", "TSUpdate", "TSInstallLanguages" },
        config = function()
            vim.api.nvim_create_user_command("TSInstallLanguages", function()
                require("mason")
                if vim.fn.executable("tree-sitter") ~= 1 then
                    vim.notify("Run :MasonToolsInstall to install tree-sitter-cli first", vim.log.levels.WARN)
                    return
                end
                require("nvim-treesitter").install(parsers)
            end, { desc = "Install parsers for supported languages" })
        end,
    },
    {
        "neovim/nvim-lspconfig",
        event = { "BufReadPre", "BufNewFile" },
        -- blink.cmp registers its completion capabilities before servers start.
        -- Plugins that provide a server's configuration (declared with the server) load first.
        dependencies = vim.list_extend({ "mason.nvim", "nvim-treesitter", "blink.cmp" }, plugins),
        config = function()
            for name, server in pairs(servers) do
                local config = type(server.config) == "function" and server.config() or server.config
                if config then vim.lsp.config(name, config) end
            end
            vim.lsp.enable(vim.tbl_keys(servers))
        end,
        init = function()
            for _, rules in ipairs(filetype_rules) do vim.filetype.add(rules) end
            vim.api.nvim_create_autocmd("FileType", {
                pattern = filetypes,
                callback = function(event) pcall(vim.treesitter.start, event.buf) end,
            })
            vim.api.nvim_create_autocmd("LspAttach", {
                callback = function(event)
                    local client = vim.lsp.get_client_by_id(event.data.client_id)
                    local buf = event.buf
                    if client and client:supports_method("textDocument/inlayHint", buf) then
                        vim.lsp.inlay_hint.enable(vim.g.inlay_hints ~= false, { bufnr = buf })
                    end
                    if client and client:supports_method("textDocument/foldingRange", buf) then
                        for _, win in ipairs(vim.fn.win_findbuf(buf)) do
                            vim.wo[win][0].foldexpr = "v:lua.vim.lsp.foldexpr()"
                        end
                    end
                    -- The built-in hover closes only on cursor movement and a second K enters it.
                    local function close_hover()
                        local win = vim.b[buf].lsp_floating_preview
                        if win and vim.api.nvim_win_is_valid(win) then
                            vim.api.nvim_win_close(win, true)
                            return true
                        end
                    end
                    local mappings = {
                        { "K", function()
                            if not close_hover() then
                                vim.lsp.buf.hover({ border = "rounded", max_width = 100, max_height = 30 })
                            end
                        end, "Toggle documentation" },
                        { "<Esc>", function()
                            if not close_hover() then vim.cmd.nohlsearch() end
                        end, "Close documentation" },
                        { "gd", function() Snacks.picker.lsp_definitions() end, "Go to definition" },
                        { "gD", function() Snacks.picker.lsp_declarations() end, "Go to declaration" },
                        { "grr", function() Snacks.picker.lsp_references() end, "Find references" },
                        { "gri", function() Snacks.picker.lsp_implementations() end, "Find implementations" },
                        { "grt", function() Snacks.picker.lsp_type_definitions() end, "Go to type definition" },
                        { "grc", function() Snacks.picker.lsp_incoming_calls() end, "Callers (incoming calls)" },
                        { "grC", function() Snacks.picker.lsp_outgoing_calls() end, "Callees (outgoing calls)" },
                        { "<leader>ca", vim.lsp.buf.code_action, "Apply fix / code action" },
                    }
                    for _, mapping in ipairs(mappings) do
                        vim.keymap.set("n", mapping[1], mapping[2], { buffer = buf, desc = mapping[3] })
                    end
                end,
            })
            require("user.diagnostics").setup()
            -- Servers return no hints while still indexing and do not always ask for
            -- a refresh afterwards. Re-request once loading finishes, only for
            -- buffers that are still empty, so existing hints do not flicker.
            vim.api.nvim_create_autocmd("LspProgress", {
                pattern = "end",
                callback = function(event)
                    if vim.g.inlay_hints == false then return end
                    local client = vim.lsp.get_client_by_id(event.data.client_id)
                    for buf in pairs(client and client.attached_buffers or {}) do
                        if vim.api.nvim_buf_is_loaded(buf) and #vim.lsp.inlay_hint.get({ bufnr = buf }) == 0
                            and client:supports_method("textDocument/inlayHint", buf) then
                            vim.lsp.inlay_hint.enable(false, { bufnr = buf })
                            vim.lsp.inlay_hint.enable(true, { bufnr = buf })
                        end
                    end
                end,
            })
            -- Runs during plugin init, before snacks is set up, so require it explicitly.
            require("snacks").toggle.new({
                id = "inlay_hints",
                name = "Inlay Hints",
                get = function() return vim.g.inlay_hints ~= false end,
                set = function(state)
                    vim.g.inlay_hints = state
                    vim.lsp.inlay_hint.enable(state)
                    -- Buffers are enabled individually on attach, so update each one too.
                    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                        if vim.api.nvim_buf_is_loaded(buf) then
                            vim.lsp.inlay_hint.enable(state, { bufnr = buf })
                        end
                    end
                end,
            }):map("<leader>uh")
        end,
    },
    {
        -- On demand only, never on save (SPEC 3.3.8). Filetypes without a declared
        -- formatter use the language server's formatting.
        "stevearc/conform.nvim",
        cmd = "ConformInfo",
        keys = {
            -- conform reports a missing formatter or a failed run itself.
            { "<leader>cf", function()
                require("conform").format({ async = true, lsp_format = "fallback" })
            end, desc = "Format buffer" },
        },
        opts = { formatters_by_ft = formatters },
    },
    {
        "saghen/blink.cmp",
        version = "1.*", -- release tags ship the prebuilt fuzzy matcher
        event = { "InsertEnter", "CmdlineEnter" },
        opts = {
            keymap = { preset = "enter" },
            completion = {
                -- Explicit: the menu opens only on Ctrl+Space (preset), never while typing.
                menu = { auto_show = false },
                documentation = { auto_show = true, auto_show_delay_ms = 200 },
            },
            signature = { enabled = true },
            sources = { default = { "lsp", "path", "snippets", "buffer" } },
            fuzzy = { implementation = "prefer_rust_with_warning" },
        },
    },
}
