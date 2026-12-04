return {
    "Civitasv/cmake-tools.nvim",
    main = "cmake-tools",
    cmd = { "CMakeGenerate", "CMakeBuild", "CMakeRun", "CMakeDebug", "CMakeSelectBuildType",
        "CMakeSelectConfigurePreset", "CMakeSelectBuildPreset", "CMakeSelectLaunchTarget", "CMakeSelectBuildTarget" },
    opts = {
        cmake_compile_commands_options = { action = "copy" },
        -- Targets owning the current file are shown on demand (<leader>ci), not as virtual text.
        cmake_virtual_text_support = false,
        cmake_executor = { name = "project-output", default_opts = { ["project-output"] = {} } },
    },
    dependencies = { "nvim-lua/plenary.nvim" },
    config = function(_, opts)
        local output = require("user.build-output")
        require("cmake-tools.executors")["project-output"] = {
            run = function(command, _, env, args, cwd, _, on_exit)
                output.start(cwd, vim.list_extend({ command }, args), { env = env, on_exit = on_exit })
            end,
            has_active_job = function() return output.running(vim.uv.cwd()) or false end,
            stop = function() output.stop(vim.uv.cwd()) end,
            show = function() output.log(vim.uv.cwd()) end,
            close = function()
                output.close_log(vim.uv.cwd())
                vim.cmd.cclose()
            end,
            is_installed = function() return true end,
        }
        require("cmake-tools").setup(opts)
    end,
}
