local M = {}

local function warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Build and run" })
end

local function state_path(root, key)
    return vim.fs.joinpath(vim.fn.stdpath("state"), "project-targets", vim.fn.sha256(root .. "\n" .. key))
end

-- The statusline reads selections every refresh, so keep them in memory.
local cache = {}
local NONE = {}

function M.forget()
    cache = {}
end

local function read(root, key)
    local path = state_path(root, key)
    local cached = cache[path]
    if cached ~= nil then
        if cached == NONE then return end
        return vim.deepcopy(cached)
    end
    local ok, value = false, nil
    if vim.fn.filereadable(path) == 1 then
        ok, value = pcall(function()
            return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
        end)
    end
    if not ok then value = nil end
    cache[path] = value == nil and NONE or value
    return vim.deepcopy(value)
end

local function write(root, key, value)
    local path = state_path(root, key)
    local staging = path .. "." .. vim.uv.os_getpid()
    local ok, err = pcall(function()
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile({ vim.json.encode(value) }, staging)
        local renamed, message = vim.uv.fs_rename(staging, path)
        if not renamed then error(message, 0) end
    end)
    cache[path] = nil
    if ok then cache[path] = vim.deepcopy(value) end
    if not ok then
        vim.fn.delete(staging)
        warn("Could not save project target: " .. err)
    end
end

function M.pick(title, targets, active, on_choice)
    local items = {}
    local active_index
    for _, target in ipairs(targets) do
        items[#items + 1] = {
            text = target.label,
            target = target,
            active = target.id == active,
        }
        if target.id == active then active_index = #items end
    end
    if #items == 0 then return warn("No targets found") end
    require("snacks").picker.pick({
        title = title,
        items = items,
        layout = { preset = "select" },
        auto_confirm = false,
        sort = { fields = { "score:desc", "idx" } },
        format = function(item)
            return {
                { item.active and "● " or "  ", "DiagnosticOk" },
                { item.text, item.active and "DiagnosticOk" or "Normal" },
            }
        end,
        on_show = function(picker)
            if active_index then
                picker.list:set_target(active_index, 1)
                picker.list:update()
            end
        end,
        confirm = function(picker, item)
            picker:close()
            if item then on_choice(item.target) end
        end,
    })
end

function M.capture(root, command, on_success)
    if vim.fn.executable(command[1]) ~= 1 then return warn(command[1] .. " is unavailable") end
    local ok, err = pcall(vim.system, command, { cwd = root, text = true }, vim.schedule_wrap(function(result)
        if result.code == 0 then
            on_success(result.stdout or "")
        else
            local message = vim.trim(result.stderr or "")
            if message == "" then message = vim.trim(result.stdout or "") end
            warn(table.concat(command, " ") .. " failed" .. (message ~= "" and "\n" .. message or ""))
        end
    end))
    if not ok then warn(tostring(err)) end
end

local function choose(root, tool, title, targets, auto_select)
    local selected = M.selected(root, tool)
    local function save(target) write(root, tool, target) end
    if auto_select and #targets == 1 then
        save(targets[1])
        vim.notify("Selected " .. targets[1].label)
    else
        M.pick(title, targets, selected and selected.id, save)
    end
end

local function dotnet_targets(root)
    local solutions, projects = {}, {}
    for name, kind in vim.fs.dir(root) do
        if kind == "file" then
            if name:match("%.slnx?$") then
                solutions[#solutions + 1] = { id = name, label = name }
            elseif name:match("%.csproj$") then
                projects[#projects + 1] = { id = name, label = name }
            end
        end
    end
    table.sort(solutions, function(a, b) return a.id < b.id end)
    table.sort(projects, function(a, b) return a.id < b.id end)
    return solutions, projects
end

--- Detect the build system at a project root.
---@return "cmake"|"cargo"|"dotnet"|"npm"|nil
function M.tool(root)
    if vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1 then return "cmake" end
    if vim.fn.filereadable(vim.fs.joinpath(root, "Cargo.toml")) == 1 then return "cargo" end
    for name, kind in vim.fs.dir(root) do
        if kind == "file" and (name:match("%.csproj$") or name:match("%.slnx?$")) then
            return "dotnet"
        end
    end
    if vim.fn.filereadable(vim.fs.joinpath(root, "package.json")) == 1 then return "npm" end
end

function M.selected(root, tool)
    local target = read(root, tool)
    if target then return target end
    if tool == "dotnet" then
        local solutions, projects = dotnet_targets(root)
        if #solutions == 0 and #projects == 1 then return projects[1] end
    end
end

function M.dotnet_pick(root)
    local solutions, projects = dotnet_targets(root)
    local function list(solution)
        M.capture(root, { "dotnet", "sln", solution.id, "list" }, function(output)
            local targets = {}
            for line in vim.gsplit(output, "\n", { plain = true }) do
                local path = vim.trim(line):gsub("\\", "/")
                if path:match("%.csproj$") then
                    targets[#targets + 1] = { id = path, label = path, solution = solution.id }
                end
            end
            choose(root, "dotnet", "C# Projects · " .. solution.id, targets)
        end)
    end
    if #solutions == 0 then
        choose(root, "dotnet", "C# Projects", projects, true)
    elseif #solutions == 1 then
        list(solutions[1])
    else
        local active = M.selected(root, "dotnet")
        M.pick("C# Solutions", solutions, active and active.solution, list)
    end
end

function M.cargo_pick(root)
    M.capture(root, { "cargo", "metadata", "--no-deps", "--format-version=1" }, function(output)
        local ok, metadata = pcall(vim.json.decode, output)
        if not ok then return warn("Could not read Cargo project metadata") end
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
        choose(root, "cargo", "Cargo Targets", targets)
    end)
end

function M.cargo_profile(root)
    return read(vim.fs.normalize(root), "cargo-profile") or "dev"
end

local function apply_rust_analyzer_profile(settings, profile)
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
    rust.check.extraArgs = vim.list_extend(args, { "--profile", profile })
end

function M.rust_analyzer_init(params, config)
    config.settings = config.settings or {}
    if config.root_dir then
        apply_rust_analyzer_profile(config.settings, M.cargo_profile(config.root_dir))
        params.initializationOptions = config.settings["rust-analyzer"]
    end
end

local function cargo_profiles(root)
    local profiles = { { id = "dev", label = "dev" }, { id = "release", label = "release" } }
    local manifest = table.concat(vim.fn.readfile(vim.fs.joinpath(root, "Cargo.toml")), "\n")
    local ok, parser = pcall(vim.treesitter.get_string_parser, manifest, "toml")
    if not ok or not parser then
        warn("Run :TSInstallLanguages to discover custom Cargo profiles")
        return profiles
    end

    local seen = { dev = true, release = true }
    local function add(name)
        if name and name:match("^[%w_-]+$") and not seen[name] then
            seen[name] = true
            profiles[#profiles + 1] = { id = name, label = name }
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
    return profiles
end

function M.cargo_profile_pick(root)
    root = vim.fs.normalize(root)
    M.pick("Cargo Profiles", cargo_profiles(root), M.cargo_profile(root), function(profile)
        write(root, "cargo-profile", profile.id)
        for _, client in ipairs(vim.lsp.get_clients({ name = "rust_analyzer" })) do
            if client.config.root_dir and vim.fs.normalize(client.config.root_dir) == root then
                apply_rust_analyzer_profile(client.settings, profile.id)
                client:notify("workspace/didChangeConfiguration", { settings = client.settings })
            end
        end
    end)
end

local function artifact_key(profile, target)
    return "cargo-artifacts\n" .. profile .. "\n" .. (target and target.id or "")
end

function M.cargo_output(root, target, profile, result)
    local messages, executables = {}, {}
    for line in vim.gsplit(result.stdout or "", "\n", { plain = true, trimempty = true }) do
        local ok, event = pcall(vim.json.decode, line)
        if not ok or type(event) ~= "table" then
            messages[#messages + 1] = line
        elseif event.reason == "compiler-message" and type(event.message.rendered) == "string" then
            messages[#messages + 1] = event.message.rendered
        elseif event.reason == "compiler-artifact" and type(event.executable) == "string" then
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
    if result.code == 0 then
        write(root, artifact_key(profile, target), vim.fn.uniq(executables))
    end
    return table.concat(messages, "\n")
end

function M.cargo_executables(root, target, profile)
    local paths = read(root, artifact_key(profile, target))
    if paths == nil and target and profile == "dev" then
        local legacy = read(root, "artifact\n" .. target.id)
        if type(legacy) == "string" then paths = { legacy } end
    end
    return paths
end

return M
