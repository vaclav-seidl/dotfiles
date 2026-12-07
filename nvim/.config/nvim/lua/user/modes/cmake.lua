-- CMake: profiles (presets in CMakeUserPresets.json), targets and builds through
-- cmake-tools.nvim, whose own commands also run in the shared output (lua/plugins/cmake.lua).
-- cmake-tools is loaded only by actions; the statusline reads its saved session instead.
local tests = require("user.tests")

local M = {
    name = "CMake",
    markers = { "CMakeLists.txt" },
    -- Saving a CMake file can start an automatic configure; actions wait for it to finish.
    wait_after_save = true,
    executables = { "cmake", "ctest" },
}

-- CMake projects default to C and C++; report C only when project() names C without CXX.
function M.language(root)
    local ok, lines = pcall(vim.fn.readfile, vim.fs.joinpath(root, "CMakeLists.txt"))
    local args = (ok and table.concat(lines, "\n") or ""):match("[Pp][Rr][Oo][Jj][Ee][Cc][Tt]%s*(%b())")
    local words = {}
    for word in (args or ""):gsub('"[^"]*"', ""):gmatch("[%w_]+") do words[word] = true end
    return (words.C and not words.CXX) and "C" or "C++"
end

-- Status ------------------------------------------------------------------------

local cmake_sessions = {}

-- Read cmake-tools' saved session without loading the plugin.
local function cmake_session(root)
    if cmake_sessions[root] == nil then
        local name = root:gsub("[/\\:]", "") .. ".lua"
        local path = vim.fs.joinpath(vim.fn.stdpath("data"), "cmake_tools_nvim", name)
        local ok, saved = pcall(dofile, path)
        cmake_sessions[root] = ok and type(saved) == "table" and saved or {}
    end
    return cmake_sessions[root]
end

local function selection(root)
    local state = cmake_session(root)
    if package.loaded["cmake-tools"] then
        local plugin = require("cmake-tools")
        state = {
            build_preset = plugin.get_build_preset(),
            configure_preset = plugin.get_configure_preset(),
            build_type = plugin.get_build_type(),
            build_target = plugin.get_build_target(),
            launch_target = plugin.get_launch_target(),
        }
    end
    local configuration = state.build_preset or state.configure_preset or state.build_type
    local selected = type(state.build_target) == "table" and #state.build_target == 1 and state.build_target[1]
    return configuration, selected or state.launch_target
end

function M.status(ctx) return selection(ctx.root) end

function M.forget() cmake_sessions = {} end

-- Project info ------------------------------------------------------------------

-- CMake targets whose sources include the file, as "name (type)".
local function owning_targets(file)
    if file == "" or not package.loaded["cmake-tools"] then return {} end
    local ok, all = pcall(function() return require("cmake-tools").get_config():build_targets_with_sources() end)
    local owners = {}
    if ok and type(all) == "table" and type(all.data) == "table" then
        for _, target in ipairs(all.data.sources or {}) do
            if target.path:lower() == file:lower() then
                owners[#owners + 1] = target.name .. " (" .. target.type:lower() .. ")"
            end
        end
    end
    return owners
end

-- A preset field, from the preset or the nearest preset it inherits from. cmake-tools merges
-- binaryDir, cacheVariables and environment down the chain, but not the other fields.
local function inherited(preset, field)
    local value = rawget(preset, field)
    if value ~= nil then return value end
    for _, parent in ipairs(rawget(preset, "inheritedPresets") or {}) do
        value = inherited(parent, field)
        if value ~= nil then return value end
    end
end

local function sorted_pairs(map, format)
    local lines = {}
    for key, value in pairs(map or {}) do
        lines[#lines + 1] = "  - `" .. key .. "` = " .. format(value)
    end
    table.sort(lines)
    return lines
end

-- The compiler CMake found when it configured the build directory, from CMakeFiles/<version>/.
local function effective_compiler(directory, language)
    local lang = language == "C" and "C" or "CXX"
    local files = vim.fn.glob(vim.fs.joinpath(directory, "CMakeFiles", "*", "CMake" .. lang .. "Compiler.cmake"), false, true)
    if #files == 0 then return end
    table.sort(files)
    local ok, text = pcall(function() return table.concat(vim.fn.readfile(files[#files]), "\n") end)
    if not ok then return end
    local function field(name) return text:match("set%(CMAKE_" .. lang .. "_COMPILER" .. name .. ' "([^"]*)"') end
    local path, id, version = field(""), field("_ID"), field("_VERSION")
    if not path or path == "" then return end
    local about = table.concat(vim.tbl_filter(function(part) return part and part ~= "" end, { id, version }), " ")
    return vim.fn.fnamemodify(path, ":~") .. (about ~= "" and (" (" .. about .. ")") or "")
end

-- The selected profile as resolved by cmake-tools: what CMakeUserPresets.json asks for.
-- Also returns the profile's build directory, which cmake-tools only adopts on its next generate.
local function cmake_profile(root, name, build_name)
    local presets = require("cmake-tools.presets")
    if not name or not presets.exists(root) then return {} end
    local ok, parsed = pcall(function() return presets:parse(root) end)
    local preset = ok and parsed and parsed:get_configure_preset(name)
    if not preset then return { "- Profile: " .. name .. " (not found in the presets)" } end
    local parents = vim.iter(rawget(preset, "inheritedPresets") or {}):map(function(p) return p.name end):totable()
    local lines = {
        "- Profile: " .. (preset.displayName or name)
            .. (#parents > 0 and (" (inherits " .. table.concat(parents, ", ") .. ")") or ""),
    }
    local generator, toolchain = inherited(preset, "generator"), inherited(preset, "toolchainFile")
    if generator then lines[#lines + 1] = "  - Generator: " .. generator end
    if toolchain then lines[#lines + 1] = "  - Toolchain file: " .. toolchain end
    if next(preset.cacheVariables or {}) then
        lines[#lines + 1] = "  - Cache variables:"
        vim.list_extend(lines, vim.tbl_map(function(line) return "  " .. line end,
            sorted_pairs(preset.cacheVariables, function(value)
                return type(value) == "table" and tostring(value.value) or tostring(value)
            end)))
    end
    if next(preset.environment or {}) then
        lines[#lines + 1] = "  - Environment:"
        vim.list_extend(lines, vim.tbl_map(function(line) return "  " .. line end,
            sorted_pairs(preset.environment, function(value) return tostring(value) end)))
    end
    local build = build_name and parsed:get_build_preset(build_name)
    if build then
        local about = {}
        if build.jobs then about[#about + 1] = "jobs " .. build.jobs end
        local build_targets = build:get_build_target()
        if build_targets then about[#about + 1] = "targets " .. table.concat(build_targets, ", ") end
        if build.configuration then about[#about + 1] = build.configuration end
        lines[#lines + 1] = "  - Build preset: " .. build_name
            .. (#about > 0 and (" (" .. table.concat(about, ", ") .. ")") or "")
    end
    local directory = preset.binaryDirExpanded
    return lines, directory and vim.fs.normalize(vim.fs.joinpath(root, directory))
end

function M.info(ctx)
local root = ctx.root
    local cmake = require("cmake-tools")
    local session = cmake_session(root)
    local lines, directory = cmake_profile(root, cmake.get_configure_preset() or session.configure_preset,
        cmake.get_build_preset() or session.build_preset)
    directory = directory or tostring(cmake.get_build_directory())
    -- cmake-tools expands ${variant:...} only once a build type is selected.
    if directory:find("${", 1, true) then
        lines[#lines + 1] = "- Build directory: set when a configuration is selected"
    else
        lines[#lines + 1] = "- Build directory: " .. vim.fn.fnamemodify(directory, ":~:.")
        local compiler = effective_compiler(directory, require("user.project-mode").language(root, "cmake"))
        lines[#lines + 1] = "- Compiler: " .. (compiler or "known after the first configure")
    end
    local ok, path = pcall(cmake.get_launch_target_path)
    if ok and type(path) == "string" then lines[#lines + 1] = "- Executable: " .. vim.fn.fnamemodify(path, ":~:.") end
    local owners = owning_targets(vim.api.nvim_buf_get_name(0))
    if #owners > 0 then lines[#lines + 1] = "- This file is in: " .. table.concat(owners, ", ") end
    return lines
end

-- Actions -----------------------------------------------------------------------

local function plugin()
    local cmake = require("cmake-tools")
    return cmake, cmake.get_config()
end

local function selected_target()
    local cmake = plugin()
    local targets = cmake.get_build_target()
    if targets and #targets == 1 then return targets[1] end
    return cmake.get_launch_target()
end

local function select_launch_target(target)
    local cmake, config = plugin()
    local entry = target and cmake.get_model_info()[target]
    config.launch_target = entry and entry.type == "EXECUTABLE" and target or nil
end

local function launch_path()
    local cmake, config = plugin()
    select_launch_target(selected_target())
    local path = config.launch_target and cmake.get_launch_target_path()
    return type(path) == "string" and path or nil
end

local function project_presets(root)
    local presets = require("cmake-tools.presets")
    return presets.exists(root) and presets:parse(root) or nil
end

-- The selected profile (configure preset), if the project has presets.
local function profile()
    local name = plugin().get_configure_preset()
    local presets = name and project_presets(vim.uv.cwd())
    return presets and presets:get_configure_preset(name)
end

-- cmake-tools' environment plus the selected profile's (e.g. a MinGW toolchain on PATH).
-- CMake applies a preset's environment only to --preset commands; plain builds, CTest and
-- the built program need it too.
local function environment(base)
    local preset = profile()
    return vim.tbl_extend("force", preset and preset.environment or {}, base or {})
end

-- The profile's binaryDir. cmake-tools reports its own default (out/${variant:buildType})
-- until it has configured the profile, so read the preset first.
local function build_directory()
    local preset = profile()
    local directory = preset and preset.binaryDirExpanded
    if directory then return vim.fs.normalize(vim.fs.joinpath(vim.uv.cwd(), directory)) end
    return tostring(plugin().get_build_directory())
end

-- Where to run or debug a target, from the profile's vendor data (nil: the project root):
--   "vendor": { "nvim": { "workingDirectories": { "<target>": "${sourceDir}/..." } } }
local function working_directory(target)
    local preset = profile()
    local vendor = preset and inherited(preset, "vendor")
    local directories = type(vendor) == "table" and vendor.nvim and vendor.nvim.workingDirectories
    local directory = target and directories and directories[target]
    if type(directory) ~= "string" then return end
    local root = vim.uv.cwd()
    return vim.fs.normalize((directory:gsub("%${sourceDir}", function() return root end)))
end

-- A profile is a visible configure preset, plus the first build preset that points at it.
local function select_profile(presets, name)
    local _, config = plugin()
    local preset = presets:get_configure_preset(name)
    config.configure_preset = name
    config.build_type = preset:get_build_type()
    config.build_preset = nil
    for _, build_preset in ipairs(presets.buildPresets or {}) do
        if build_preset.configurePreset == name then
            config.build_preset = build_preset.name
            break
        end
    end
end

local function pick_profile(ctx, presets, on_choice)
    local cmake = plugin()
    local entries = {}
    for _, name in ipairs(presets:get_configure_preset_names()) do
        local preset = presets:get_configure_preset(name)
        entries[#entries + 1] = { id = name, label = preset.displayName or name }
    end
    ctx.pick("CMake Profiles", entries, cmake.get_configure_preset(), function(profile)
        if vim.uv.cwd() ~= ctx.root then return end
        select_profile(presets, profile.id)
        on_choice()
    end)
end

function M.build(ctx, done)
    local cmake, config = plugin()
    local presets = project_presets(ctx.root)
    local target = selected_target()
    if presets and not cmake.get_configure_preset() then
        return pick_profile(ctx, presets, function()
            cmake.generate({}, function(result)
                if result:is_ok() then M.build(ctx, done) end
            end)
        end)
    end
    -- A profile chosen outside the mode (or restored by cmake-tools) has no build preset yet.
    if presets and not cmake.get_build_preset() and profile() then
        select_profile(presets, cmake.get_configure_preset())
    end
    if presets and not cmake.get_build_preset() then
        local command = { "cmake", "--build", build_directory() }
        local configuration = cmake.get_build_type()
        if configuration then vim.list_extend(command, { "--config", configuration }) end
        if target then vim.list_extend(command, { "--target", target }) end
        ctx.task(command, { on_success = done, env = environment(cmake.get_build_environment()) })
    else
        cmake.build({ target = target }, function(result)
            if target then config.build_target = { target } end
            if result:is_ok() and done then done() end
        end)
    end
end

function M.run(ctx)
    local cmake, config = plugin()
    local path = launch_path()
    if path and vim.fn.executable(path) == 1 then
        ctx.launch({
            command = vim.list_extend({ path }, cmake.get_launch_args()),
            env = environment(cmake.get_run_environment()),
            cwd = working_directory(config.launch_target),
        })
    else
        ctx.warn("Select and build a CMake executable first")
    end
end

-- Without a selected target, ask for an executable first.
local function build_then(ctx, after)
    local cmake, config = plugin()
    if selected_target() then return M.build(ctx, after) end
    cmake.select_launch_target(true, function(result)
        if result:is_ok() then
            config.build_target = { result.data }
            M.build(ctx, after)
        end
    end)
end

function M.build_run(ctx) build_then(ctx, function() M.run(ctx) end) end

-- A built target starts directly, with the run environment and working directory;
-- otherwise the debugger asks for the program.
function M.debug(ctx)
    build_then(ctx, function()
        local cmake, config = plugin()
        local path = launch_path()
        if not path then return ctx.debug() end
        ctx.debug_config({
            name = "Debug " .. config.launch_target,
            type = "codelldb",
            request = "launch",
            program = path,
            args = cmake.get_launch_args(),
            cwd = working_directory(config.launch_target) or ctx.root,
            env = environment(cmake.get_run_environment()),
        })
    end)
end

function M.clean(ctx)
    local cmake = plugin()
    local directory = build_directory()
    if vim.fn.filereadable(vim.fs.joinpath(directory, "CMakeCache.txt")) ~= 1 then
        return ctx.warn("No configured CMake build directory to clean")
    end
    local command = { require("cmake-tools.const").cmake_command, "--build", directory, "--target", "clean" }
    local configuration = cmake.get_build_type()
    if configuration then vim.list_extend(command, { "--config", configuration }) end
    ctx.task(command, { operation = "Clean", env = environment(cmake.get_build_environment()) })
end

function M.configure(ctx)
    local cmake = plugin()
    local function regenerate(selection)
        if selection and not selection:is_ok() then return end
        cmake.generate({}, function(result)
            if result:is_ok() and #vim.lsp.get_clients({ name = "qmlls" }) > 0 then
                vim.cmd.lsp({ args = { "restart", "qmlls" } })
            end
        end)
    end
    local presets = project_presets(ctx.root)
    if presets then
        pick_profile(ctx, presets, regenerate)
    else
        cmake.select_build_type(regenerate)
    end
end

function M.select_target(ctx)
    local cmake, config = plugin()
    local function pick()
        if vim.uv.cwd() ~= ctx.root then return end
        local result = cmake.get_build_targets()
        if not result:is_ok() then return ctx.warn("Could not read CMake targets") end
        local entries = {}
        for index, name in ipairs(result.data.targets) do
            entries[#entries + 1] = { id = name, label = result.data.display_targets[index] or name }
        end
        ctx.pick("CMake Targets", entries, selected_target(), function(target)
            if vim.uv.cwd() ~= ctx.root then return end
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

M.test = {
    -- GoogleTest: TEST(Suite, Name), TEST_F, TEST_P, TYPED_TEST, as registered by gtest_discover_tests.
    nearest = function()
        local suite, name = tests.above("^%s*[%u_]*TEST[%u_]*%s*%(%s*([%w_]+)%s*,%s*([%w_]+)")
        return suite and ("^" .. suite .. "%." .. name .. "$"):gsub("%%", "\\")
    end,
    -- Build the configured directory, then CTest with the active configuration.
    commands = function(_, filter)
        local cmake = require("cmake-tools")
        local directory = build_directory()
        if vim.fn.filereadable(vim.fs.joinpath(directory, "CMakeCache.txt")) ~= 1 then
            return nil, "Build the CMake project once before running tests"
        end
        local configuration = cmake.get_build_type()
        local build = { "cmake", "--build", directory }
        local ctest = { "ctest", "--test-dir", directory, "--output-on-failure" }
        if configuration then
            vim.list_extend(build, { "--config", configuration })
            vim.list_extend(ctest, { "-C", configuration })
        end
        if filter then vim.list_extend(ctest, { "-R", filter }) end
        return { build, ctest }, nil, environment(cmake.get_build_environment())
    end,
}

-- Tooling -----------------------------------------------------------------------

-- GCC, Clang and MSVC diagnostics, and CMake's own errors.
M.errorformat = {
    "%E%f(%l\\,%c): error %m",
    "%W%f(%l\\,%c): warning %m",
    "%E%f(%l): error %m",
    "%W%f(%l): warning %m",
    "%E%f:%l:%c: error: %m",
    "%E%f:%l:%c: fatal error: %m",
    "%W%f:%l:%c: warning: %m",
    "%ECMake Error at %f:%l (%m",
    "%WCMake Warning at %f:%l (%m",
}

M.filetypes = { "c", "cpp", "cmake", "qml" }
M.parsers = { "cpp", "cmake", "qmljs" }
M.mason = { "codelldb" }

M.lsp = {
    clangd = { mason = "clangd" },
    neocmake = { mason = "neocmakelsp" },
    -- qmlls resolves the project's own QML modules from the selected build directory.
    qmlls = {
        mason = "qmlls",
        config = {
            filetypes = { "qml" },
            root_markers = { ".qmlls.ini", "CMakeLists.txt", ".git" },
            cmd = function(dispatchers, config)
                local command = { "qmlls", "-E" }
                local root = config.root_dir
                if root and root == vim.uv.cwd()
                    and vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1 then
                    local directory = build_directory()
                    if vim.fn.isdirectory(directory) == 1 then
                        vim.list_extend(command, { "-b", directory })
                    end
                end
                return vim.lsp.rpc.start(command, dispatchers, { cwd = root })
            end,
        },
    },
}

-- codelldb for C and C++ executables (Cargo declares the same adapter).
function M.dap(tools)
    local command = vim.fn.has("win32") == 1
        and vim.fs.joinpath(tools.mason, "codelldb", "extension", "adapter", "codelldb.exe") or "codelldb"
    local native = {
        { name = "Launch executable", type = "codelldb", request = "launch",
            program = tools.program(), cwd = "${workspaceFolder}" },
    }
    return {
        adapters = {
            codelldb = { type = "server", port = "${port}", executable = { command = command, args = { "--port", "${port}" } } },
        },
        configurations = { c = native, cpp = native },
    }
end

M.plugins = {
    {
        "Civitasv/cmake-tools.nvim",
        main = "cmake-tools",
        cmd = { "CMakeGenerate", "CMakeBuild", "CMakeRun", "CMakeDebug", "CMakeSelectBuildType",
            "CMakeSelectConfigurePreset", "CMakeSelectBuildPreset", "CMakeSelectLaunchTarget", "CMakeSelectBuildTarget" },
        opts = {
            cmake_compile_commands_options = { action = "copy" },
            -- Targets owning the current file are shown on demand (<leader>cpi), not as virtual text.
            cmake_virtual_text_support = false,
            cmake_executor = { name = "project-output", default_opts = { ["project-output"] = {} } },
        },
        dependencies = { "nvim-lua/plenary.nvim" },
        -- cmake-tools' own configure and build jobs run in the shared output panel.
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
    },
}

return M
