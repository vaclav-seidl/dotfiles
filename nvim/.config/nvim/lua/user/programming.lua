local targets = require("user.project-targets")

local output = require("user.build-output")
local notify = output.warn

local function command_args(command)
    if command[1] == "npm" and vim.fn.has("win32") == 1 then
        return { "cmd.exe", "/d", "/c", unpack(command) }
    end
    return command
end

local function terminal(command, root, env)
    vim.cmd("botright new")
    vim.bo.bufhidden = "hide"
    local buf = vim.api.nvim_get_current_buf()
    local ok, job = pcall(vim.fn.jobstart, command_args(command), { cwd = root, term = true, env = env and next(env) and env or nil })
    if not ok or job <= 0 then
        vim.cmd.close()
        notify("Could not start " .. command[1])
    else
        output.record_run(root, buf)
    end
end

-- Start the debugger, pre-filling its program prompt with the executable just built.
local function debug(program)
    vim.g.debug_program = program
    require("dap").continue()
end

local commands = {
    cargo = { "cargo", "build" },
    dotnet = { "dotnet", "build" },
    npm = { "npm", "run", "build" },
}

local function project(root)
    local command = commands[targets.tool(root)]
    return command and vim.deepcopy(command)
end

local function run_choice(items, prompt, on_choice)
    if #items == 1 then
        on_choice(items[1])
    elseif #items > 1 then
        vim.ui.select(items, { prompt = prompt }, function(item)
            if item then on_choice(item) end
        end)
    end
end

local function run_project(root, tool)
    if vim.fn.executable(tool) ~= 1 then return notify(tool .. " is unavailable") end
    if tool == "cargo" then
        local result = vim.system(
            { "cargo", "metadata", "--no-deps", "--format-version=1" },
            { cwd = root, text = true }
        ):wait(5000)
        local ok, metadata = pcall(vim.json.decode, result.stdout or "")
        if not ok or result.code ~= 0 then return notify("Could not read Cargo project metadata") end
        local binaries = {}
        local suffix = vim.fn.has("win32") == 1 and ".exe" or ""
        for _, package in ipairs(metadata.packages) do
            for _, target in ipairs(package.targets) do
                if vim.tbl_contains(target.kind, "bin") then
                    local path = vim.fs.joinpath(metadata.target_directory, "debug", target.name .. suffix)
                    if vim.fn.executable(path) == 1 then binaries[#binaries + 1] = path end
                end
            end
        end
        if #binaries == 0 then return notify("Build a Cargo executable first") end
        run_choice(binaries, "Select built Cargo executable", function(path) terminal({ path }, root) end)
    elseif tool == "dotnet" then
        local projects = {}
        for path, kind in vim.fs.dir(root, {
            depth = math.huge,
            skip = function(name)
                local dir = vim.fs.basename(name)
                return dir ~= ".git" and dir ~= "bin" and dir ~= "obj" and dir ~= "node_modules"
            end,
        }) do
            if kind == "file" and path:match("%.csproj$") then projects[#projects + 1] = path end
        end
        if #projects == 0 then return notify("No C# project found in " .. root) end
        table.sort(projects)
        run_choice(projects, "Select .NET startup project", function(path)
            terminal({ "dotnet", "run", "--no-build", "--project", path }, root)
        end)
    else
        terminal({ "npm", "start" }, root)
    end
end

local function build(root, command, opts)
    opts = opts or {}
    local operation = opts.operation or "Build"
    output.start(root, command, {
        spawn = command_args(command),
        env = opts.env,
        operation = operation,
        on_exit = function(code)
            if code ~= 0 then
                notify(operation .. " failed for " .. root)
            elseif opts.on_success then
                opts.on_success()
            else
                vim.notify(operation .. " succeeded")
            end
        end,
    })
end

local cleaners = {
    cargo = function(root, target)
        local command = { "cargo", "clean", "--profile", targets.cargo_profile(root) }
        if target then vim.list_extend(command, { "--package", target.package }) end
        return command
    end,
    dotnet = function(_, target)
        return { "dotnet", "clean", target and target.id or nil }
    end,
    npm = function(root)
        local manifest = vim.fn.readfile(vim.fs.joinpath(root, "package.json"))
        local ok, package = pcall(vim.json.decode, table.concat(manifest, "\n"))
        if not ok or type(package) ~= "table" or type(package.scripts) ~= "table"
            or type(package.scripts.clean) ~= "string" then
            return nil, "This npm project needs a clean script in package.json"
        end
        return { "npm", "run", "clean" }
    end,
}

local function cmake_action(action, root)
    local cmake = require("cmake-tools")
    local config = cmake.get_config()
    local function selected_target()
        local targets = cmake.get_build_target()
        if targets and #targets == 1 then return targets[1] end
        return cmake.get_launch_target()
    end

    local function select_launch_target(target)
        local entry = target and cmake.get_model_info()[target]
        config.launch_target = entry and entry.type == "EXECUTABLE" and target or nil
    end

    local function run()
        select_launch_target(selected_target())
        local path = config.launch_target and cmake.get_launch_target_path()
        if type(path) == "string" and vim.fn.executable(path) == 1 then
            terminal(vim.list_extend({ path }, cmake.get_launch_args()), root, cmake.get_run_environment())
        else
            notify("Select and build a CMake executable first")
        end
    end

    local presets = require("cmake-tools.presets")
    local project_presets = presets.exists(root) and presets:parse(root) or nil

    -- A profile is a visible configure preset, plus the first build preset that points at it.
    local function select_profile(name)
        local preset = project_presets:get_configure_preset(name)
        config.configure_preset = name
        config.build_type = preset:get_build_type()
        config.build_preset = nil
        for _, build_preset in ipairs(project_presets.buildPresets or {}) do
            if build_preset.configurePreset == name then
                config.build_preset = build_preset.name
                break
            end
        end
    end

    local function pick_profile(on_choice)
        local entries = {}
        for _, name in ipairs(project_presets:get_configure_preset_names()) do
            local preset = project_presets:get_configure_preset(name)
            entries[#entries + 1] = { id = name, label = preset.displayName or name }
        end
        targets.pick("CMake Profiles", entries, cmake.get_configure_preset(), function(profile)
            if vim.uv.cwd() ~= root then return end
            select_profile(profile.id)
            on_choice()
        end)
    end

    local function build_selected(on_success)
        local target = selected_target()
        if project_presets and not cmake.get_configure_preset() then
            return pick_profile(function()
                cmake.generate({}, function(result)
                    if result:is_ok() then build_selected(on_success) end
                end)
            end)
        end
        if project_presets and not cmake.get_build_preset() then
            local command = { "cmake", "--build", tostring(cmake.get_build_directory()) }
            local configuration = cmake.get_build_type()
            if configuration then vim.list_extend(command, { "--config", configuration }) end
            if target then vim.list_extend(command, { "--target", target }) end
            build(root, command, { on_success = on_success, env = cmake.get_build_environment() })
        else
            cmake.build({ target = target }, function(result)
                if target then config.build_target = { target } end
                if result:is_ok() and on_success then on_success() end
            end)
        end
    end

    if action == "build" then
        build_selected()
    elseif action == "clean" then
        local directory = tostring(cmake.get_build_directory())
        if vim.fn.filereadable(vim.fs.joinpath(directory, "CMakeCache.txt")) ~= 1 then
            return notify("No configured CMake build directory to clean")
        end
        local command = { require("cmake-tools.const").cmake_command, "--build", directory, "--target", "clean" }
        local configuration = cmake.get_build_type()
        if configuration then vim.list_extend(command, { "--config", configuration }) end
        build(root, command, { operation = "Clean", env = cmake.get_build_environment() })
    elseif action == "build_run" or action == "build_debug" then
        local after = action == "build_run" and run or function()
            select_launch_target(selected_target())
            local path = config.launch_target and cmake.get_launch_target_path()
            debug(type(path) == "string" and path or nil)
        end
        if selected_target() then
            build_selected(after)
        else
            cmake.select_launch_target(true, function(result)
                if result:is_ok() then
                    config.build_target = { result.data }
                    build_selected(after)
                end
            end)
        end
    elseif action == "run" then
        run()
    elseif action == "configuration" then
        local function regenerate(selection)
            if selection and not selection:is_ok() then return end
            cmake.generate({}, function(result)
                if result:is_ok() and #vim.lsp.get_clients({ name = "qmlls" }) > 0 then
                    vim.cmd.lsp({ args = { "restart", "qmlls" } })
                end
            end)
        end
        if project_presets then
            pick_profile(regenerate)
        else
            cmake.select_build_type(regenerate)
        end
    else
        local function pick()
            if vim.uv.cwd() ~= root then return end
            local result = cmake.get_build_targets()
            if not result:is_ok() then return notify("Could not read CMake targets") end
            local entries = {}
            for index, name in ipairs(result.data.targets) do
                entries[#entries + 1] = { id = name, label = result.data.display_targets[index] or name }
            end
            targets.pick("CMake Targets", entries, selected_target(), function(target)
                if vim.uv.cwd() ~= root then return end
                config.build_target = { target.id }
                select_launch_target(target.id)
            end)
        end
        if cmake.get_build_targets():is_ok() then
            pick()
        else
            cmake.generate({}, function(result)
                if result:is_ok() then pick() end
            end)
        end
    end
end

local function run_dotnet(root, target)
    if vim.fn.filereadable(vim.fs.joinpath(root, target.id)) ~= 1 then
        return notify("Selected C# project is missing. Use <leader>ct to select another project.")
    end
    targets.capture(root, {
        "dotnet", "msbuild", target.id, "-nologo", "-getProperty:OutputType,TargetFramework,TargetFrameworks",
    }, function(output)
        local ok, evaluation = pcall(vim.json.decode, output)
        if not ok or not evaluation.Properties then return notify("Could not evaluate " .. target.id) end
        local properties = evaluation.Properties
        if properties.OutputType ~= "Exe" and properties.OutputType ~= "WinExe" then
            return notify("Select an executable C# project with <leader>ct")
        end
        local command = { "dotnet", "run", "--no-build", "--project", target.id }
        if properties.TargetFramework == "" and properties.TargetFrameworks ~= "" then
            vim.list_extend(command, { "--framework", properties.TargetFrameworks:match("^[^;]+") })
        end
        terminal(command, root)
    end)
end

local function run_cargo(root, target, profile)
    if target and not target.runnable then
        return notify("Select a Cargo binary or executable example with <leader>ct")
    end
    local paths = targets.cargo_executables(root, target, profile)
    if not paths and not target and profile == "dev" then return run_project(root, "cargo") end
    local executables = vim.tbl_filter(function(path) return vim.fn.executable(path) == 1 end, paths or {})
    if #executables == 0 then return notify("Build an executable with the " .. profile .. " profile first") end
    run_choice(executables, "Select built Cargo executable", function(path) terminal({ path }, root) end)
end

local function action(kind)
    local root = vim.uv.cwd()
    local test = kind:match("^test_(.+)")
    local save = test or kind == "build" or kind == "build_run" or kind == "build_debug" or kind == "run"
    local was_running = output.running(root)
    if save and not require("user.save-buffers")() then return end
    local is_cmake = vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1
    -- Saving a CMake file can start an automatic configure job.
    if is_cmake and save and not was_running and output.after_success(root, function()
        if vim.uv.cwd() == root then action(kind) end
    end) then return end
    if test then
        local tool = targets.tool(root)
        if not tool then return notify("Open Neovim at a CMake, Cargo, .NET, or npm project root") end
        return require("user.tests").run(test, root, tool, build, notify)
    end
    if is_cmake then return cmake_action(kind, root) end
    local command = project(root)
    if kind == "build_debug" and (not command or command[1] == "npm") then return debug() end
    if not command then return notify("Open Neovim at a CMake, Cargo, .NET, or npm project root") end
    local tool = command[1]
    if kind == "configuration" then
        if tool == "cargo" then return targets.cargo_profile_pick(root) end
        return notify("The build configuration picker currently supports CMake and Cargo")
    elseif kind == "target" then
        if tool == "cargo" then return targets.cargo_pick(root) end
        if tool == "dotnet" then return targets.dotnet_pick(root) end
        return notify("This build system has no target picker")
    end

    local target = targets.selected(root, tool)
    if kind == "clean" then
        local clean = cleaners[tool]
        if not clean then return notify("This build system has no clean handler") end
        local clean_command, message = clean(root, target)
        if not clean_command then return notify(message) end
        return build(root, clean_command, { operation = "Clean" })
    end
    local after_build
    local function run() run_project(root, tool) end
    local function debug_built() debug() end
    if target and tool == "dotnet" then
        command[#command + 1] = target.id
        run = function() run_dotnet(root, target) end
        debug_built = function()
            targets.capture(root, { "dotnet", "msbuild", target.id, "-nologo", "-getProperty:TargetPath" },
                function(path) debug(vim.trim(path)) end)
        end
    elseif tool == "cargo" then
        local profile = targets.cargo_profile(root)
        if target then
            vim.list_extend(command, { "--package", target.package, target.flag })
            if target.flag ~= "--lib" then command[#command + 1] = target.name end
        end
        vim.list_extend(command, { "--profile", profile })
        run = function() run_cargo(root, target, profile) end
        debug_built = function()
            local paths = vim.tbl_filter(function(path) return vim.fn.executable(path) == 1 end,
                targets.cargo_executables(root, target, profile) or {})
            debug(paths[1])
        end
        -- The build shows readable output; a second, near-instant JSON pass lists the executables.
        after_build = function(done)
            local json = vim.list_extend(vim.deepcopy(command), { "--message-format=json" })
            targets.capture(root, json, function(stdout)
                targets.cargo_output(root, target, profile, { stdout = stdout, code = 0 })
                done()
            end)
        end
    end

    if kind == "run" then
        run()
    else
        local on_success = (kind == "build_run" and run) or (kind == "build_debug" and debug_built) or nil
        if after_build then
            local next_step = on_success or function() vim.notify("Build succeeded") end
            on_success = function() after_build(next_step) end
        end
        build(root, command, { on_success = on_success })
    end
end

for _, mapping in ipairs({
    { "o", output.log, "Show last build output" },
    { "e", output.errors, "Find build errors and warnings" },
    { "l", output.run_log, "Show last run output" },
    { ".", output.rerun, "Rerun last build, test or task" },
    { "i", function() require("user.build-status").show() end, "Show project info" },
}) do
    vim.keymap.set("n", "<leader>c" .. mapping[1], function()
        mapping[2](vim.uv.cwd())
    end, { desc = mapping[3] })
end

for _, mapping in ipairs({
    { "b", "build", "Build project" },
    { "c", "build_run", "Build and run project" },
    { "r", "run", "Run built program" },
    { "x", "clean", "Clean project build artifacts" },
    { "s", "configuration", "Select build configuration" },
    { "t", "target", "Select project or target" },
}) do
    vim.keymap.set("n", "<leader>c" .. mapping[1], function() action(mapping[2]) end, { desc = mapping[3] })
end

for _, mapping in ipairs({
    { "a", "test_all", "Run all tests" },
    { "n", "test_nearest", "Run nearest test" },
    { "l", "test_last", "Rerun last tests" },
}) do
    vim.keymap.set("n", "<leader>T" .. mapping[1], function() action(mapping[2]) end, { desc = mapping[3] })
end

return {
    --- Build the selected target, then start debugging it.
    debug = function() action("build_debug") end,
}
