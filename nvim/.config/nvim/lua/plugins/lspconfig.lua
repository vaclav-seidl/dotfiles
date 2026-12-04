local servers = {
    clangd = "clangd",
    qmlls = "qmlls",
    neocmake = "neocmakelsp",
    roslyn = "roslyn",
    lemminx = "lemminx",
    rust_analyzer = "rust-analyzer",
    vtsls = "vtsls",
    eslint = "eslint-lsp",
    angularls = "angular-language-server",
    lua_ls = "lua-language-server",
}

local tools = vim.tbl_values(servers)
vim.list_extend(tools, { "codelldb", "netcoredbg", "js-debug-adapter", "tree-sitter-cli" })
table.sort(tools)

local parsers = {
    "cpp", "c_sharp", "rust", "typescript", "tsx", "javascript", "html", "css", "angular",
    "qmljs", "cmake", "xml", "toml",
}

return {
    {
        "mason-org/mason.nvim",
        cmd = { "Mason", "MasonInstall", "MasonUpdate" },
        opts = {
            registries = {
                "github:mason-org/mason-registry",
                "github:Crashdummyy/mason-registry",
            },
        },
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
        "seblyng/roslyn.nvim",
        lazy = true,
        opts = { broad_search = true },
    },
    {
        "neovim/nvim-lspconfig",
        event = { "BufReadPre", "BufNewFile" },
        -- blink.cmp registers its completion capabilities before servers start.
        dependencies = { "mason.nvim", "roslyn.nvim", "nvim-treesitter", "blink.cmp" },
        config = function()
            vim.lsp.config("qmlls", {
                filetypes = { "qml" },
                root_markers = { ".qmlls.ini", "CMakeLists.txt", ".git" },
                cmd = function(dispatchers, config)
                    local command = { "qmlls", "-E" }
                    local root = config.root_dir
                    if root and root == vim.uv.cwd()
                        and vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1 then
                        local directory = tostring(require("cmake-tools").get_build_directory())
                        if vim.fn.isdirectory(directory) == 1 then
                            vim.list_extend(command, { "-b", directory })
                        end
                    end
                    return vim.lsp.rpc.start(command, dispatchers, { cwd = root })
                end,
            })
            vim.lsp.config("lua_ls", {
                settings = { Lua = { runtime = { version = "LuaJIT" }, hint = { enable = true } } },
            })
            local typescript_hints = {
                inlayHints = {
                    parameterNames = { enabled = "literals" },
                    parameterTypes = { enabled = true },
                    variableTypes = { enabled = true },
                    propertyDeclarationTypes = { enabled = true },
                    functionLikeReturnTypes = { enabled = true },
                    enumMemberValues = { enabled = true },
                },
            }
            vim.lsp.config("vtsls", {
                settings = { typescript = typescript_hints, javascript = typescript_hints },
            })
            vim.lsp.config("roslyn", {
                settings = {
                    ["csharp|inlay_hints"] = {
                        csharp_enable_inlay_hints_for_implicit_object_creation = true,
                        csharp_enable_inlay_hints_for_implicit_variable_types = true,
                        csharp_enable_inlay_hints_for_lambda_parameter_types = true,
                        csharp_enable_inlay_hints_for_types = true,
                        dotnet_enable_inlay_hints_for_parameters = true,
                        dotnet_enable_inlay_hints_for_literal_parameters = true,
                        dotnet_enable_inlay_hints_for_other_parameters = true,
                        dotnet_suppress_inlay_hints_for_parameters_that_match_argument_name = true,
                        dotnet_suppress_inlay_hints_for_parameters_that_match_method_intent = true,
                    },
                },
            })
            local rust_before_init = vim.lsp.config.rust_analyzer.before_init
            vim.lsp.config("rust_analyzer", {
                before_init = function(params, config)
                    require("user.project-targets").rust_analyzer_init(params, config)
                    if rust_before_init then rust_before_init(params, config) end
                end,
            })
            vim.lsp.enable(vim.tbl_keys(servers))
        end,
        init = function()
            vim.filetype.add({ extension = { axaml = "xml" } })
            vim.api.nvim_create_autocmd("FileType", {
                pattern = { "c", "cpp", "cs", "rust", "typescript", "typescriptreact", "javascript",
                    "javascriptreact", "html", "htmlangular", "css", "qml", "cmake", "xml", "lua", "markdown" },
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
                        { "<leader>ca", vim.lsp.buf.code_action, "Apply fix / code action" },
                        { "<leader>cf", function() vim.lsp.buf.format({ bufnr = buf, async = true }) end, "Format buffer" },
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
        "saghen/blink.cmp",
        version = "1.*", -- release tags ship the prebuilt fuzzy matcher
        event = { "InsertEnter", "CmdlineEnter" },
        opts = {
            keymap = { preset = "enter" },
            completion = {
                documentation = { auto_show = true, auto_show_delay_ms = 200 },
            },
            signature = { enabled = true },
            sources = { default = { "lsp", "path", "snippets", "buffer" } },
            fuzzy = { implementation = "prefer_rust_with_warning" },
        },
    },
}
