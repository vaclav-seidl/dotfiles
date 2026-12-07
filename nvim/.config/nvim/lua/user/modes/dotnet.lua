-- .NET: solutions (.sln, .slnx) and projects, built and run with the dotnet CLI.
local tests = require("user.tests")

local function root_files(root, pattern)
    local found = {}
    for name, kind in vim.fs.dir(root) do
        if kind == "file" and name:match(pattern) then found[#found + 1] = { id = name, label = name } end
    end
    table.sort(found, function(a, b) return a.id < b.id end)
    return found
end

-- The selected project; a lone project without a solution is selected implicitly.
local function selected(ctx)
    local target = ctx.target()
    if target then return target end
    local solutions, projects = root_files(ctx.root, "%.slnx?$"), root_files(ctx.root, "%.csproj$")
    if #solutions == 0 and #projects == 1 then return projects[1] end
end

local function pick_target(ctx)
    local solutions, projects = root_files(ctx.root, "%.slnx?$"), root_files(ctx.root, "%.csproj$")
    local function list(solution)
        ctx.capture({ "dotnet", "sln", solution.id, "list" }, function(output)
            local targets = {}
            for line in vim.gsplit(output, "\n", { plain = true }) do
                local path = vim.trim(line):gsub("\\", "/")
                if path:match("%.csproj$") then
                    targets[#targets + 1] = { id = path, label = path, solution = solution.id }
                end
            end
            ctx.choose_target("C# Projects · " .. solution.id, targets)
        end)
    end
    if #solutions == 0 then
        ctx.choose_target("C# Projects", projects, true)
    elseif #solutions == 1 then
        list(solutions[1])
    else
        local active = selected(ctx)
        ctx.pick("C# Solutions", solutions, active and active.solution, list)
    end
end

-- Split a command line into arguments; double quotes group words and are removed.
local function split_arguments(text)
    local args, current, quoted = {}, nil, false
    for char in (text or ""):gmatch(".") do
        if char == '"' then
            quoted, current = not quoted, current or ""
        elseif char:match("%s") and not quoted then
            if current then args[#args + 1], current = current, nil end
        else
            current = (current or "") .. char
        end
    end
    if current then args[#args + 1] = current end
    return args
end

-- The launch profile dotnet run would use: the first "Project" profile, in file order, in
-- the project's Properties/launchSettings.json; nil without one.
local function launch_profile(project_dir)
    local file = io.open(vim.fs.joinpath(project_dir, "Properties", "launchSettings.json"), "r")
    if not file then return end
    -- Visual Studio writes the file with a UTF-8 byte-order mark, which the decoder rejects.
    local text = file:read("*a"):gsub("^\239\187\191", "")
    file:close()
    local ok, settings = pcall(vim.json.decode, text)
    if not ok or type(settings) ~= "table" or type(settings.profiles) ~= "table" then return end
    -- Decoded JSON keeps no key order, so order the profiles by where they appear.
    local section = text:find('"profiles"%s*:') or 1
    local first, first_at
    for name, profile in pairs(settings.profiles) do
        local at = text:find('"' .. vim.pesc(name) .. '"%s*:', section)
        if type(profile) == "table" and profile.commandName == "Project" and at and (not first_at or at < first_at) then
            first, first_at = profile, at
            first.name = name
        end
    end
    return first
end

-- MSBuild properties of a project; multi-targeted projects use their first framework,
-- like dotnet run without --framework would ask for.
local run_properties = "OutputType,TargetFramework,TargetFrameworks,TargetPath,RunCommand,RunArguments,RunWorkingDirectory"
local function evaluate(ctx, project, framework, on_done)
    local query = { "dotnet", "msbuild", project, "-nologo", "-getProperty:" .. run_properties }
    if framework then query[#query + 1] = "-property:TargetFramework=" .. framework end
    ctx.capture(query, function(output)
        local ok, evaluation = pcall(vim.json.decode, output)
        if not ok or type(evaluation) ~= "table" or not evaluation.Properties then
            return ctx.warn("Could not evaluate " .. project)
        end
        local properties = evaluation.Properties
        if not framework and properties.TargetFramework == "" and properties.TargetFrameworks ~= "" then
            return evaluate(ctx, project, properties.TargetFrameworks:match("^[^;]+"), on_done)
        end
        on_done(properties)
    end)
end

-- What dotnet run would start for a project, started directly instead of through the
-- dotnet run launcher, so Run, Stop and the resource usage see the program itself.
-- Calls on_ready({ command, args, cwd, env, program, profile }): args are the program's
-- own arguments and program is the assembly, both for the debugger.
local function launch_spec(ctx, project, on_ready)
    evaluate(ctx, project, nil, function(properties)
        if properties.OutputType ~= "Exe" and properties.OutputType ~= "WinExe" then
            return ctx.warn("Select an executable C# project with <leader>cpt")
        end
        local project_dir = vim.fs.dirname(vim.fs.joinpath(ctx.root, project))
        local profile = launch_profile(project_dir)
        local env, program_args = {}, {}
        local cwd = properties.RunWorkingDirectory ~= "" and properties.RunWorkingDirectory or project_dir
        if profile then
            for key, value in pairs(type(profile.environmentVariables) == "table" and profile.environmentVariables or {}) do
                env[key] = tostring(value)
            end
            -- dotnet run passes applicationUrl as ASPNETCORE_URLS unless the profile sets it.
            if type(profile.applicationUrl) == "string" and not env.ASPNETCORE_URLS then
                env.ASPNETCORE_URLS = profile.applicationUrl
            end
            if type(profile.commandLineArgs) == "string" then
                program_args = split_arguments(profile.commandLineArgs)
            end
            if type(profile.workingDirectory) == "string" then
                cwd = vim.fs.joinpath(project_dir, profile.workingDirectory)
            end
        end
        -- RunArguments are for RunCommand (e.g. `exec app.dll` for the dotnet host);
        -- the profile's arguments are the program's own.
        local command = vim.list_extend({ properties.RunCommand }, split_arguments(properties.RunArguments))
        on_ready({
            command = vim.list_extend(command, program_args),
            args = program_args,
            cwd = vim.fs.normalize(cwd),
            env = env,
            program = properties.TargetPath,
            profile = profile and profile.name,
        })
    end)
end

-- Without a selection, offer every C# project below the root.
local function run_any(ctx)
    if vim.fn.executable("dotnet") ~= 1 then return ctx.warn("dotnet is unavailable") end
    local projects = {}
    for path, kind in vim.fs.dir(ctx.root, {
        depth = math.huge,
        skip = function(name)
            local dir = vim.fs.basename(name)
            return dir ~= ".git" and dir ~= "bin" and dir ~= "obj" and dir ~= "node_modules"
        end,
    }) do
        if kind == "file" and path:match("%.csproj$") then projects[#projects + 1] = path end
    end
    if #projects == 0 then return ctx.warn("No C# project found in " .. ctx.root) end
    table.sort(projects)
    ctx.choose(projects, "Select .NET startup project", function(path)
        launch_spec(ctx, path, ctx.launch)
    end)
end

local function run(ctx)
    local target = selected(ctx)
    if not target then return run_any(ctx) end
    if vim.fn.filereadable(vim.fs.joinpath(ctx.root, target.id)) ~= 1 then
        return ctx.warn("Selected C# project is missing. Use <leader>cpt to select another project.")
    end
    launch_spec(ctx, target.id, ctx.launch)
end

local function build(ctx, done)
    local target = selected(ctx)
    ctx.task({ "dotnet", "build", target and target.id or nil }, { on_success = done })
end

-- The project that owns the current file, for solutions with several test projects.
local function owning_project(root)
    local file = vim.api.nvim_buf_get_name(0)
    if file == "" then return end
    local project = vim.fs.find(function(name) return name:match("%.csproj$") end, {
        path = vim.fs.dirname(file), upward = true, stop = vim.fs.dirname(root), type = "file",
    })[1]
    return project and vim.fs.relpath(root, project) or nil
end

local inlay_hints = {
    csharp_enable_inlay_hints_for_implicit_object_creation = true,
    csharp_enable_inlay_hints_for_implicit_variable_types = true,
    csharp_enable_inlay_hints_for_lambda_parameter_types = true,
    csharp_enable_inlay_hints_for_types = true,
    dotnet_enable_inlay_hints_for_parameters = true,
    dotnet_enable_inlay_hints_for_literal_parameters = true,
    dotnet_enable_inlay_hints_for_other_parameters = true,
    dotnet_suppress_inlay_hints_for_parameters_that_match_argument_name = true,
    dotnet_suppress_inlay_hints_for_parameters_that_match_method_intent = true,
}

return {
    name = ".NET",
    markers = { "*.sln", "*.slnx", "*.csproj", "*.fsproj" },
    executables = { "dotnet" },
    language = function(root)
        return (#root_files(root, "%.fsproj$") > 0 and #root_files(root, "%.csproj$") == 0) and "F#" or "C#"
    end,

    build = build,
    run = run,
    debug = function(ctx)
        local target = selected(ctx)
        build(ctx, function()
            if not target then return ctx.debug() end
            -- The assembly with the run's arguments, environment and working directory.
            launch_spec(ctx, target.id, function(spec)
                ctx.debug_config({
                    name = "Debug " .. vim.fn.fnamemodify(target.id, ":t:r"),
                    type = "coreclr",
                    request = "launch",
                    program = spec.program,
                    args = spec.args,
                    cwd = spec.cwd,
                    env = spec.env,
                })
            end)
        end)
    end,
    clean = function(ctx)
        local target = selected(ctx)
        ctx.task({ "dotnet", "clean", target and target.id or nil }, { operation = "Clean" })
    end,
    select_target = pick_target,
    status = function(ctx)
        local target = selected(ctx)
        return nil, target and vim.fn.fnamemodify(target.id, ":t:r")
    end,

    test = {
        nearest = function(ctx)
            local filter = tests.path({ method_declaration = true, class_declaration = true, record_declaration = true }, ".")
            return filter, filter and owning_project(ctx.root)
        end,
        commands = function(ctx, filter, scope)
            local command = { "dotnet", "test" }
            if scope then
                command[#command + 1] = scope
            else
                local target = selected(ctx)
                if target and target.solution then command[#command + 1] = target.solution end
            end
            if filter then vim.list_extend(command, { "--filter", "FullyQualifiedName~" .. filter }) end
            return { command }
        end,
    },

    -- Tooling -------------------------------------------------------------------

    -- MSBuild diagnostics (the project directory resolves relative paths) and stack frames.
    errorformat = {
        "%E%f(%l\\,%c): error %m",
        "%W%f(%l\\,%c): warning %m",
        "%E%f(%l): error %m",
        "%W%f(%l): warning %m",
        "%\\s%#at %m in %f:line %l",
    },

    -- Avalonia markup is XML (lemminx).
    filetype = { extension = { axaml = "xml" } },
    filetypes = { "cs", "xml" },
    parsers = { "c_sharp", "xml" },
    mason = { "netcoredbg" },
    -- Roslyn comes from this registry.
    mason_registries = { "github:Crashdummyy/mason-registry" },

    lsp = {
        roslyn = {
            mason = "roslyn",
            plugin = "roslyn.nvim",
            config = { settings = { ["csharp|inlay_hints"] = inlay_hints } },
        },
        lemminx = { mason = "lemminx" },
    },

    dap = function(tools)
        local command = vim.fn.has("win32") == 1
            and vim.fs.joinpath(tools.mason, "netcoredbg", "netcoredbg", "netcoredbg.exe") or "netcoredbg"
        return {
            adapters = { coreclr = { type = "executable", command = command, args = { "--interpreter=vscode" } } },
            configurations = {
                cs = { { name = "Launch .NET assembly", type = "coreclr", request = "launch",
                    program = tools.program(".dll"), cwd = "${workspaceFolder}" } },
            },
        }
    end,

    plugins = {
        { "seblyng/roslyn.nvim", lazy = true, opts = { broad_search = true } },
    },
}
