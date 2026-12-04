return {
    {
        "mfussenegger/nvim-dap",
        dependencies = { "mason.nvim" },
        keys = {
            { "<leader>dc", function()
                -- A new session builds the selected target first; a running one just continues.
                if require("dap").session() then
                    require("dap").continue()
                else
                    require("user.programming").debug()
                end
            end, desc = "Build and debug, or continue" },
            { "<leader>db", function() require("dap").toggle_breakpoint() end, desc = "Toggle breakpoint" },
            { "<leader>dn", function() require("dap").step_over() end, desc = "Step over" },
            { "<leader>di", function() require("dap").step_into() end, desc = "Step into" },
            { "<leader>do", function() require("dap").step_out() end, desc = "Step out" },
            { "<leader>dt", function() require("dap").terminate() end, desc = "Terminate debugging" },
        },
        config = function()
            local dap = require("dap")
            dap.listeners.on_config.save_buffers = function(config)
                if require("user.save-buffers")() then return config end
                return vim.tbl_extend("force", config, { save_failed = dap.ABORT })
            end
            local packages = vim.fs.joinpath(vim.env.MASON, "packages")
            local codelldb, netcoredbg = "codelldb", "netcoredbg"
            if vim.fn.has("win32") == 1 then
                codelldb = vim.fs.joinpath(packages, "codelldb", "extension", "adapter", "codelldb.exe")
                netcoredbg = vim.fs.joinpath(packages, "netcoredbg", "netcoredbg", "netcoredbg.exe")
            end
            dap.adapters.codelldb = {
                type = "server", port = "${port}",
                executable = { command = codelldb, args = { "--port", "${port}" } },
            }
            dap.adapters.coreclr = {
                type = "executable", command = netcoredbg, args = { "--interpreter=vscode" },
            }
            local js = {
                type = "server", host = "127.0.0.1", port = "${port}",
                executable = {
                    command = "node",
                    args = {
                        vim.fs.joinpath(packages, "js-debug-adapter", "js-debug", "src", "dapDebugServer.js"),
                        "${port}", "127.0.0.1",
                    },
                },
            }
            dap.adapters["pwa-node"] = js
            dap.adapters["pwa-chrome"] = js
            dap.adapters.node = js
            dap.adapters.chrome = js

            local function executable(extension)
                return function()
                    -- Pre-filled with the executable just built by <leader>dc, when known.
                    local default = vim.g.debug_program or (vim.fn.getcwd() .. "/")
                    vim.g.debug_program = nil
                    return coroutine.create(function(co)
                        vim.ui.input({ prompt = "Program to debug: ", default = default, completion = "file" },
                            function(path)
                                if path and path ~= "" and vim.fn.filereadable(path) == 1
                                    and (not extension or vim.endswith(path, extension)) then
                                    coroutine.resume(co, vim.fn.fnamemodify(path, ":p"))
                                else
                                    coroutine.resume(co, dap.ABORT)
                                end
                            end)
                    end)
                end
            end

            local native = {
                { name = "Launch executable", type = "codelldb", request = "launch",
                    program = executable(), cwd = "${workspaceFolder}" },
            }
            for _, ft in ipairs({ "c", "cpp", "rust" }) do
                dap.configurations[ft] = native
            end
            dap.configurations.cs = {
                { name = "Launch .NET assembly", type = "coreclr", request = "launch",
                    program = executable(".dll"), cwd = "${workspaceFolder}" },
            }
            local javascript = {
                { name = "Launch current file in Node", type = "pwa-node", request = "launch",
                    program = "${file}", cwd = "${workspaceFolder}", sourceMaps = true },
                { name = "Launch Chrome", type = "pwa-chrome", request = "launch",
                    url = function() return vim.fn.input("Application URL: ", "http://localhost:4200") end,
                    webRoot = "${workspaceFolder}" },
            }
            for _, ft in ipairs({ "javascript", "javascriptreact", "typescript", "typescriptreact" }) do
                dap.configurations[ft] = javascript
            end
        end,
    },
    {
        "igorlfs/nvim-dap-view",
        main = "dap-view",
        dependencies = { "nvim-dap" },
        keys = { { "<leader>dv", "<cmd>DapViewToggle<cr>", desc = "Inspect variables and call stack" } },
        opts = {},
    },
}
