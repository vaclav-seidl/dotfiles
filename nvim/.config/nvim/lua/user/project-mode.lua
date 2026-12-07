-- Project mode: the build system that build, run, test and the statusline dispatch on.
-- Each mode is one file, lua/user/modes/<id>.lua (see lua/user/modes/README.md); this module
-- detects which mode applies, lets <leader>cpm override it, and gives modes a context with
-- the shared plumbing (tasks, runs, pickers, saved state).
--
-- The project root is the working directory. Opening a file outside the current project
-- changes it to the file's project root; <leader>cpr picks another root, remembered.
local M = {}

local function read(path)
    local ok, lines = pcall(vim.fn.readfile, path)
    return ok and table.concat(lines, "\n") or nil
end

---@alias ProjectMode "cmake"|"cargo"|"dotnet"|"python"|"node"

--- Modes in detection priority: the first one whose markers match is the default.
--- Adding a mode: create lua/user/modes/<id>.lua and list its id here.
M.order = { "cmake", "cargo", "dotnet", "python", "node" }

--- Mode specs by id, loaded on first use.
M.modes = setmetatable({}, {
    __index = function(modes, id)
        if not vim.tbl_contains(M.order, id) then return nil end
        local spec = require("user.modes." .. id)
        rawset(modes, id, spec)
        return spec
    end,
})

--- Every mode spec, in detection order. The tooling interfaces (language servers, Mason,
--- parsers, debug adapters, plugins, health) collect their declarations from these.
function M.all()
    return vim.tbl_map(function(id) return M.modes[id] end, M.order)
end

-- A marker is a file name, or a glob such as "*.csproj", matched at the root.
local function has_marker(root, marker)
    if not marker:find("[*?%[]") then return vim.uv.fs_stat(vim.fs.joinpath(root, marker)) ~= nil end
    local pattern = vim.glob.to_lpeg(marker)
    for name in vim.fs.dir(root) do
        if pattern:match(name) then return true end
    end
    return false
end

local function matches(spec, root)
    if spec.detect then return spec.detect(root) end
    for _, marker in ipairs(spec.markers or {}) do
        if has_marker(root, marker) then return true end
    end
    return false
end

-- The statusline asks every refresh, so keep detection and choices in memory.
-- Choices kept across restarts: modes[root] = mode id, roots[detected root] = chosen root.
local cache = {}
local state
local state_path = vim.fs.joinpath(vim.fn.stdpath("state"), "project-mode.json")

local function load_state()
    if not state then
        local ok, value = pcall(vim.json.decode, read(state_path) or "")
        value = ok and type(value) == "table" and value or {}
        state = { modes = type(value.modes) == "table" and value.modes or {},
            roots = type(value.roots) == "table" and value.roots or {} }
    end
    return state
end

local function save_state()
    local ok, err = pcall(function()
        vim.fn.mkdir(vim.fs.dirname(state_path), "p")
        vim.fn.writefile({ vim.json.encode(load_state()) }, state_path)
    end)
    if not ok then vim.notify("Could not save project choices: " .. err, vim.log.levels.WARN, { title = "Project" }) end
end

local function entry(root)
    if not cache[root] then cache[root] = {} end
    return cache[root]
end

local function memo(root, key, compute)
    local values = entry(root)
    if values[key] == nil then values[key] = compute() or false end
    return values[key] or nil
end

--- Every mode whose markers exist at the root, in priority order.
---@return ProjectMode[]
function M.detect(root)
    return memo(root, "detected", function()
        return vim.tbl_filter(function(id) return matches(M.modes[id], root) end, M.order)
    end)
end

--- The mode chosen with <leader>cpm, if it still applies to the root.
---@return ProjectMode|nil
function M.selected(root)
    local id = load_state().modes[root]
    return id and vim.tbl_contains(M.detect(root), id) and id or nil
end

--- The active mode: the selected one, else the first detected one.
---@return ProjectMode|nil
function M.get(root)
    return M.selected(root) or M.detect(root)[1]
end

function M.language(root, id)
    id = id or M.get(root)
    local language = id and M.modes[id].language
    if type(language) ~= "function" then return language end
    return memo(root, "language:" .. id, function() return language(root) end)
end

--- The tool shown in the badge: the package manager for Node, the mode name otherwise.
function M.tool(root, id)
    id = id or M.get(root)
    if not id then return end
    local tool = M.modes[id].tool
    return tool and memo(root, "tool:" .. id, function() return tool(root) end) or M.modes[id].name
end

function M.badge(root, id)
    id = id or M.get(root)
    return id and (M.language(root, id) .. "/" .. M.tool(root, id)) or ""
end

--- "CMake, Cargo, .NET, or Node", for messages about unsupported roots.
function M.supported()
    local names = vim.tbl_map(function(id) return M.modes[id].name end, M.order)
    return table.concat(names, ", ", 1, #names - 1) .. ", or " .. names[#names]
end

-- Context ---------------------------------------------------------------------

-- npm, pnpm and yarn install as .cmd shims on Windows.
local function command_args(command)
    local shim = command[1] == "npm" or command[1] == "pnpm" or command[1] == "yarn"
    if shim and vim.fn.has("win32") == 1 then return { "cmd.exe", "/d", "/c", unpack(command) } end
    return command
end

--- The context a mode's functions receive: the project root and the shared plumbing.
--- Everything is resolved at call time, so it is cheap to build and safe to keep.
function M.context(root)
    return memo(root, "context", function()
        local id = M.get(root)
        local function state() return require("user.project-state") end
        local function output() return require("user.build-output") end
        local ctx = { root = root, mode = id }
        --- Report a problem with an action.
        function ctx.warn(message) output().warn(message) end
        --- Saved per project across restarts; values are JSON-encodable.
        function ctx.get(key) return state().get(root, key) end
        function ctx.set(key, value) state().set(root, key, value) end
        --- The target chosen with <leader>cpt, saved under the mode id.
        function ctx.target() return state().get(root, id) end
        --- Let the user choose a target from items { id, label, ... }; auto_select takes a single one.
        function ctx.choose_target(title, items, auto_select) state().choose(root, id, title, items, auto_select) end
        --- A Snacks picker over items { id, label }, highlighting the active id.
        function ctx.pick(title, items, active, on_choice) state().pick(title, items, active, on_choice) end
        --- Run a command quietly at the root and pass its stdout to on_success.
        function ctx.capture(command, on_success) state().capture(root, command, on_success) end
        --- Run a build, test or clean as a tracked task: progress, quickfix, output on failure.
        --- opts: operation ("Build"), env, on_success (default: a "succeeded" notification),
        --- name (shown in the task list; default: the command).
        function ctx.task(command, opts)
            opts = opts or {}
            local operation = opts.operation or "Build"
            output().start(root, command, {
                spawn = command_args(command),
                env = opts.env,
                operation = operation,
                name = opts.name,
                on_exit = function(code)
                    if code ~= 0 then
                        ctx.warn(operation .. " failed for " .. root)
                    elseif opts.on_success then
                        opts.on_success()
                    else
                        vim.notify(operation .. " succeeded")
                    end
                end,
            })
        end
        --- Run a program in the shared panel; it accepts keyboard input. The spec names the
        --- program itself (not a launcher such as `dotnet run`), so stop, the process monitor
        --- and exit codes see it: { command = { program, args... }, env = {}?, cwd = root? }.
        function ctx.launch(spec)
            output().run(root, spec.command, { spawn = command_args(spec.command), env = spec.env, cwd = spec.cwd })
        end
        --- Call on_choice with the only item, or let the user choose among several.
        function ctx.choose(items, prompt, on_choice)
            if #items == 1 then
                on_choice(items[1])
            elseif #items > 1 then
                vim.ui.select(items, { prompt = prompt }, function(item)
                    if item then on_choice(item) end
                end)
            end
        end
        --- Start the debugger, pre-filling its program prompt (nil: ask).
        function ctx.debug(program)
            vim.g.debug_program = program
            require("dap").continue()
        end
        --- Start the debugger with a complete nvim-dap launch configuration.
        function ctx.debug_config(config) require("dap").run(config) end
        return ctx
    end)
end

--- Select a mode for the root, or nil to go back to detection. Kept across restarts.
function M.set(root, id)
    load_state().modes[root] = id
    save_state()
    entry(root).context = nil
    vim.api.nvim_exec_autocmds("User", { pattern = "ProjectModeChanged", data = { root = root, mode = M.get(root) } })
    vim.cmd.redrawstatus({ bang = true })
end

function M.pick(root)
    local detected = M.detect(root)
    if #detected == 0 then
        return vim.notify("Open Neovim at a " .. M.supported() .. " project root", vim.log.levels.WARN,
            { title = "Project mode" })
    end
    local current = M.selected(root)
    local items = { { label = "Auto (" .. M.badge(root, detected[1]) .. ")", active = not current } }
    for _, id in ipairs(detected) do
        items[#items + 1] = { id = id, label = M.badge(root, id), active = current == id }
    end
    vim.ui.select(items, {
        prompt = "Project mode",
        format_item = function(item) return (item.active and "● " or "  ") .. item.label end,
    }, function(item)
        if item and vim.uv.cwd() == root then M.set(root, item.id) end
    end)
end

-- Project root --------------------------------------------------------------

local function inside(path, dir)
    return path == dir or vim.startswith(path, dir:gsub("/$", "") .. "/")
end

-- Dependencies and tool caches hold Cargo.toml and package.json too (rustup's standard
-- library, Cargo's registry, plugin checkouts, node_modules), so jumping to a definition
-- there must not move the project. Such folders are never adopted automatically.
local function ignored(dir)
    for part in vim.gsplit(dir, "/", { plain = true }) do
        if part:sub(1, 1) == "." or part == "node_modules" or part == "target" then return true end
    end
    for _, base in ipairs({ vim.fn.stdpath("data"), vim.fn.stdpath("cache"), vim.env.VIMRUNTIME }) do
        if base and inside(dir, vim.fs.normalize(base)) then return true end
    end
    return false
end

local home = vim.fs.normalize(vim.uv.os_homedir() or "")

--- Folders above a file that are projects (have mode markers), innermost first, ending at
--- the Git repository root, which is listed even without markers. Never above home.
function M.root_candidates(file)
    local git = vim.fs.root(file, ".git")
    git = git and vim.fs.normalize(git)
    local dirs = {}
    for dir in vim.fs.parents(file) do
        if #M.detect(dir) > 0 or dir == git then dirs[#dirs + 1] = dir end
        if dir == git or dir == home then break end
    end
    return dirs, git
end

-- The root detection proposes: the outermost project folder in the Git repository (a Cargo
-- workspace, the top CMakeLists.txt), or without Git the nearest one.
local function detected_root(file)
    local candidates, git = M.root_candidates(file)
    local projects = vim.tbl_filter(function(dir) return #M.detect(dir) > 0 end, candidates)
    local root = git and projects[#projects] or projects[1]
    return root and not ignored(root) and root or nil
end

--- The project root for a file, and how it was found: the root chosen with <leader>cpr for
--- it ("remembered"), else the detected one.
function M.root_for(file)
    local detected = detected_root(file)
    local chosen = detected and load_state().roots[detected]
    if chosen and inside(file, chosen) and vim.fn.isdirectory(chosen) == 1 then return chosen, "remembered" end
    return detected, "detected"
end

local function switch(root, how)
    vim.fn.chdir(root)
    local badge = M.badge(root)
    vim.notify(vim.fn.fnamemodify(root, ":~") .. (badge ~= "" and ("  " .. badge) or "") .. " (" .. how .. ")",
        vim.log.levels.INFO, { title = "Project root" })
end

-- Follow the current file into its project, unless it already belongs to the working
-- directory's project. A working directory that is no project (such as home) never holds one.
local function follow(buf)
    if vim.bo[buf].buftype ~= "" then return end
    local file = vim.api.nvim_buf_get_name(buf)
    if file == "" or vim.fn.filereadable(file) == 0 then return end
    file = vim.fs.normalize(file)
    local cwd = vim.fs.normalize(vim.uv.cwd())
    local cwd_is_project = M.get(cwd) ~= nil or vim.uv.fs_stat(vim.fs.joinpath(cwd, ".git")) ~= nil
    if cwd_is_project and inside(file, cwd) then return end
    local root, how = M.root_for(file)
    if root and root ~= cwd then switch(root, how) end
end

--- Pick the project root among the folders above the current file. A choice other than the
--- detected root is remembered for files under it.
function M.pick_root()
    local file = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
    file = file ~= "" and vim.fs.normalize(file) or vim.fs.normalize(vim.uv.cwd()) .. "/."
    local candidates = M.root_candidates(file)
    if #candidates == 0 then
        return vim.notify("No project folder above " .. vim.fn.fnamemodify(file, ":~:."), vim.log.levels.WARN,
            { title = "Project root" })
    end
    local detected, cwd = detected_root(file), vim.fs.normalize(vim.uv.cwd())
    local items = vim.tbl_map(function(dir)
        local badge = M.badge(dir)
        return { dir = dir, active = dir == cwd, label = vim.fn.fnamemodify(dir, ":~")
            .. "  " .. (badge ~= "" and badge or "Git") .. (dir == detected and "  (detected)" or "") }
    end, candidates)
    vim.ui.select(items, {
        prompt = "Project root",
        format_item = function(item) return (item.active and "● " or "  ") .. item.label end,
    }, function(item)
        if not item then return end
        if detected then
            load_state().roots[detected] = item.dir ~= detected and item.dir or nil
            save_state()
        end
        switch(item.dir, "selected")
    end)
end

--- Lualine component: the badge for the working directory.
function M.statusline()
    local root = vim.uv.cwd()
    return root and M.badge(root):gsub("%%", "%%%%") or ""
end

function M.forget()
    cache, state = {}, nil
    if package.loaded["user.project-state"] then require("user.project-state").forget() end
    -- Only modes already loaded can hold cached data.
    for _, spec in pairs(M.modes) do
        if spec.forget then spec.forget() end
    end
end

local group = vim.api.nvim_create_augroup("ProjectMode", { clear = true })
vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained" }, { group = group, callback = M.forget })
vim.api.nvim_create_autocmd("BufEnter", { group = group, callback = function(event) follow(event.buf) end })

return M
