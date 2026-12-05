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
        ctx.launch({ "dotnet", "run", "--no-build", "--project", path })
    end)
end

local function run(ctx)
    local target = selected(ctx)
    if not target then return run_any(ctx) end
    if vim.fn.filereadable(vim.fs.joinpath(ctx.root, target.id)) ~= 1 then
        return ctx.warn("Selected C# project is missing. Use <leader>cpt to select another project.")
    end
    ctx.capture({
        "dotnet", "msbuild", target.id, "-nologo", "-getProperty:OutputType,TargetFramework,TargetFrameworks",
    }, function(output)
        local ok, evaluation = pcall(vim.json.decode, output)
        if not ok or not evaluation.Properties then return ctx.warn("Could not evaluate " .. target.id) end
        local properties = evaluation.Properties
        if properties.OutputType ~= "Exe" and properties.OutputType ~= "WinExe" then
            return ctx.warn("Select an executable C# project with <leader>cpt")
        end
        local command = { "dotnet", "run", "--no-build", "--project", target.id }
        if properties.TargetFramework == "" and properties.TargetFrameworks ~= "" then
            vim.list_extend(command, { "--framework", properties.TargetFrameworks:match("^[^;]+") })
        end
        ctx.launch(command)
    end)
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
            ctx.capture({ "dotnet", "msbuild", target.id, "-nologo", "-getProperty:TargetPath" },
                function(path) ctx.debug(vim.trim(path)) end)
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
