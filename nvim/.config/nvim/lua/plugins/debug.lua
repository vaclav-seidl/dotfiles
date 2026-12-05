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
            -- Prompt for the program to debug, pre-filled with the executable just built by
            -- <leader>dc when known. Returns a value for a configuration's program field.
            local function program(extension)
                return function()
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

            -- Adapters and configurations come from the project modes (field dap).
            local tools = { dap = dap, mason = vim.fs.joinpath(vim.env.MASON, "packages"), program = program }
            for _, spec in ipairs(require("user.project-mode").all()) do
                local declared = spec.dap and spec.dap(tools) or {}
                for name, adapter in pairs(declared.adapters or {}) do dap.adapters[name] = adapter end
                for filetype, configurations in pairs(declared.configurations or {}) do
                    dap.configurations[filetype] = configurations
                end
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
