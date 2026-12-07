-- Cargo: workspace targets and profiles. Builds show readable output; a near-instant second
-- pass with --message-format=json records the executables they produced.
local tests = require("user.tests")

local M = {
    name = "Cargo",
    markers = { "Cargo.toml" },
    language = "Rust",
    executables = { "cargo" },
}

-- Profiles ----------------------------------------------------------------------

local function profile(ctx)
    return require("user.project-state").get(vim.fs.normalize(ctx.root), "cargo-profile") or "dev"
end

local function apply_rust_analyzer_profile(settings, name)
    local rust = settings["rust-analyzer"] or {}
    settings["rust-analyzer"] = rust
    rust.check = rust.check or {}
    local args = {}
    local skip_value = false
    for _, arg in ipairs(rust.check.extraArgs or {}) do
        if skip_value then
            skip_value = false
        elseif arg == "--profile" then
            skip_value = true
        elseif arg ~= "--release" and not vim.startswith(arg, "--profile=") then
            args[#args + 1] = arg
        end
    end
    rust.check.extraArgs = vim.list_extend(args, { "--profile", name })
end

--- rust-analyzer checks with the selected profile (called from its before_init).
function M.rust_analyzer_init(params, config)
    config.settings = config.settings or {}
    if config.root_dir then
        apply_rust_analyzer_profile(config.settings, profile({ root = config.root_dir }))
        params.initializationOptions = config.settings["rust-analyzer"]
    end
end

-- dev, release, and the custom profiles in the workspace Cargo.toml (via the TOML parser).
local function profiles(ctx)
    local list = { { id = "dev", label = "dev" }, { id = "release", label = "release" } }
    local manifest = table.concat(vim.fn.readfile(vim.fs.joinpath(ctx.root, "Cargo.toml")), "\n")
    local ok, parser = pcall(vim.treesitter.get_string_parser, manifest, "toml")
    if not ok or not parser then
        ctx.warn("Run :TSInstallLanguages to discover custom Cargo profiles")
        return list
    end

    local seen = { dev = true, release = true }
    local function add(name)
        if name and name:match("^[%w_-]+$") and not seen[name] then
            seen[name] = true
            list[#list + 1] = { id = name, label = name }
        end
    end

    local function keys(node)
        local result = {}
        local function collect(key)
            if key:type() == "dotted_key" then
                for child in key:iter_children() do
                    if child:named() then collect(child) end
                end
            elseif key:type() == "bare_key" or key:type() == "quoted_key" then
                local value = vim.treesitter.get_node_text(key, manifest)
                if vim.startswith(value, '"') then
                    local valid, decoded = pcall(vim.json.decode, value)
                    value = valid and decoded or value
                elseif vim.startswith(value, "'") then
                    value = value:sub(2, -2)
                end
                result[#result + 1] = value
            end
        end
        if node then collect(node) end
        return result
    end

    for node in parser:parse()[1]:root():iter_children() do
        local key = keys(node:named_child(0))
        if key[1] == "profile" then
            add(key[2])
            if #key == 1 then
                local entries = node:type() == "pair" and node:named_child(1) or node
                if entries then
                    for entry in entries:iter_children() do
                        if entry:type() == "pair" then add(keys(entry:named_child(0))[1]) end
                    end
                end
            end
        end
    end
    return list
end

function M.configure(ctx)
    local root = vim.fs.normalize(ctx.root)
    ctx.pick("Cargo Profiles", profiles(ctx), profile(ctx), function(choice)
        require("user.project-state").set(root, "cargo-profile", choice.id)
        for _, client in ipairs(vim.lsp.get_clients({ name = "rust_analyzer" })) do
            if client.config.root_dir and vim.fs.normalize(client.config.root_dir) == root then
                apply_rust_analyzer_profile(client.settings, choice.id)
                client:notify("workspace/didChangeConfiguration", { settings = client.settings })
            end
        end
    end)
end

-- Targets -----------------------------------------------------------------------

function M.select_target(ctx)
    ctx.capture({ "cargo", "metadata", "--no-deps", "--format-version=1" }, function(output)
        local ok, metadata = pcall(vim.json.decode, output)
        if not ok then return ctx.warn("Could not read Cargo project metadata") end
        local targets = {}
        local flags = { bin = "--bin", example = "--example", test = "--test", bench = "--bench" }
        for _, package in ipairs(metadata.packages) do
            if vim.tbl_contains(metadata.workspace_members, package.id) then
                for _, target in ipairs(package.targets) do
                    local kind = target.kind[1]
                    local flag = flags[kind]
                    if not flag and kind ~= "custom-build" then flag = "--lib" end
                    if flag then
                        targets[#targets + 1] = {
                            id = table.concat({ package.manifest_path, kind, target.name }, "\n"),
                            label = table.concat({ package.name, kind, target.name }, " / "),
                            package = package.name,
                            manifest = package.manifest_path,
                            name = target.name,
                            kind = kind,
                            flag = flag,
                            runnable = (kind == "bin" or kind == "example") and vim.tbl_contains(target.crate_types, "bin"),
                        }
                    end
                end
            end
        end
        table.sort(targets, function(a, b) return a.label < b.label end)
        ctx.choose_target("Cargo Targets", targets)
    end)
end

function M.status(ctx)
    local target = ctx.target()
    local name = target and (target.package == target.name and target.name or target.package .. "/" .. target.name)
    return profile(ctx), name
end

-- Executables -------------------------------------------------------------------

local function artifact_key(name, target)
    return "cargo-artifacts\n" .. name .. "\n" .. (target and target.id or "")
end

-- Record the executables a JSON build pass produced for the profile and target.
local function record(ctx, target, name, stdout)
    local executables = {}
    for line in vim.gsplit(stdout or "", "\n", { plain = true, trimempty = true }) do
        local ok, event = pcall(vim.json.decode, line)
        if ok and type(event) == "table" and event.reason == "compiler-artifact" and type(event.executable) == "string" then
            if target then
                if target.runnable and vim.fs.normalize(event.manifest_path) == vim.fs.normalize(target.manifest)
                    and event.target.name == target.name and vim.tbl_contains(event.target.kind, target.kind) then
                    executables[#executables + 1] = event.executable
                end
            elseif vim.tbl_contains(event.target.kind, "bin") then
                executables[#executables + 1] = event.executable
            end
        end
    end
    ctx.set(artifact_key(name, target), vim.fn.uniq(executables))
end

local function executables(ctx, target, name)
    local paths = ctx.get(artifact_key(name, target))
    if paths == nil and target and name == "dev" then
        local legacy = ctx.get("artifact\n" .. target.id)
        if type(legacy) == "string" then paths = { legacy } end
    end
    return vim.tbl_filter(function(path) return vim.fn.executable(path) == 1 end, paths or {}), paths ~= nil
end

-- Without a target or recorded build, offer every workspace binary built with dev.
local function run_any(ctx)
    if vim.fn.executable("cargo") ~= 1 then return ctx.warn("cargo is unavailable") end
    local result = vim.system({ "cargo", "metadata", "--no-deps", "--format-version=1" },
        { cwd = ctx.root, text = true }):wait(5000)
    local ok, metadata = pcall(vim.json.decode, result.stdout or "")
    if not ok or result.code ~= 0 then return ctx.warn("Could not read Cargo project metadata") end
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
    if #binaries == 0 then return ctx.warn("Build a Cargo executable first") end
    ctx.choose(binaries, "Select built Cargo executable", function(path) ctx.launch({ command = { path } }) end)
end

-- Actions -----------------------------------------------------------------------

function M.build(ctx, done)
    local target, name = ctx.target(), profile(ctx)
    local command = { "cargo", "build" }
    if target then
        vim.list_extend(command, { "--package", target.package, target.flag })
        if target.flag ~= "--lib" then command[#command + 1] = target.name end
    end
    vim.list_extend(command, { "--profile", name })
    ctx.task(command, {
        on_success = function()
            local json = vim.list_extend(vim.deepcopy(command), { "--message-format=json" })
            ctx.capture(json, function(stdout)
                record(ctx, target, name, stdout)
                if done then done() else vim.notify("Build succeeded") end
            end)
        end,
    })
end

function M.run(ctx)
    local target, name = ctx.target(), profile(ctx)
    if target and not target.runnable then
        return ctx.warn("Select a Cargo binary or executable example with <leader>cpt")
    end
    local paths, recorded = executables(ctx, target, name)
    if not recorded and not target and name == "dev" then return run_any(ctx) end
    if #paths == 0 then return ctx.warn("Build an executable with the " .. name .. " profile first") end
    ctx.choose(paths, "Select built Cargo executable", function(path) ctx.launch({ command = { path } }) end)
end

function M.debug(ctx)
    local target, name = ctx.target(), profile(ctx)
    M.build(ctx, function() ctx.debug(executables(ctx, target, name)[1]) end)
end

function M.clean(ctx)
    local target = ctx.target()
    local command = { "cargo", "clean", "--profile", profile(ctx) }
    if target then vim.list_extend(command, { "--package", target.package }) end
    ctx.task(command, { operation = "Clean" })
end

M.test = {
    nearest = function() return tests.path({ function_item = true, mod_item = true }, "::") end,
    commands = function(ctx, filter)
        local command = { "cargo", "test" }
        local target = ctx.target()
        if target then vim.list_extend(command, { "--package", target.package }) end
        local name = profile(ctx)
        if name ~= "dev" then vim.list_extend(command, { "--profile", name }) end
        vim.list_extend(command, { "--color", "never" })
        if filter then command[#command + 1] = filter end
        return { command }
    end,
}

-- Tooling -----------------------------------------------------------------------

-- rustc errors (the location follows on a "-->" line) and test panics.
M.errorformat = {
    "%Aerror%*[^:]: %m",
    "%Z %#--> %f:%l:%c",
    "thread %m panicked at %f:%l:%c:",
}

M.filetypes = { "rust" }
-- The TOML parser also finds custom Cargo profiles.
M.parsers = { "rust", "toml" }
M.mason = { "codelldb" }

M.lsp = {
    rust_analyzer = {
        mason = "rust-analyzer",
        -- Keep nvim-lspconfig's own before_init and add the profile on top.
        config = function()
            local default = vim.lsp.config.rust_analyzer.before_init
            return {
                before_init = function(params, config)
                    M.rust_analyzer_init(params, config)
                    if default then default(params, config) end
                end,
            }
        end,
    },
}

-- codelldb for Rust executables (CMake declares the same adapter).
function M.dap(tools)
    local command = vim.fn.has("win32") == 1
        and vim.fs.joinpath(tools.mason, "codelldb", "extension", "adapter", "codelldb.exe") or "codelldb"
    return {
        adapters = {
            codelldb = { type = "server", port = "${port}", executable = { command = command, args = { "--port", "${port}" } } },
        },
        configurations = {
            rust = { { name = "Launch executable", type = "codelldb", request = "launch",
                program = tools.program(), cwd = "${workspaceFolder}" } },
        },
    }
end

return M
