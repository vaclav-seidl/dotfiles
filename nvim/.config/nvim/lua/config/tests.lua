-- Run tests through a handler for each build system. Output goes to the shared
-- build log (<leader>co) and failure locations to the quickfix list (<leader>ce).
local targets = require("config.project-targets")

local M = {}
local last = {}

local function node_name(node, buf)
    local name = node:field("name")[1]
    return name and vim.treesitter.get_node_text(name, buf)
end

-- Walk from the cursor to the enclosing nodes of the given types, innermost first.
local function enclosing(types)
    -- Parsing is asynchronous, so a freshly opened buffer may not have a tree yet.
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if parser then parser:parse() end
    local ok, node = pcall(vim.treesitter.get_node, { ignore_injections = false })
    local found = {}
    while ok and node do
        if types[node:type()] then
            local name = node_name(node, 0)
            if name then found[#found + 1] = { type = node:type(), name = name } end
        end
        node = node:parent()
    end
    return found
end

-- Search upwards from the cursor for the first line matching a Lua pattern.
local function above(pattern)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    for lnum = row, 1, -1 do
        local captures = { vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, true)[1]:match(pattern) }
        if #captures > 0 then return unpack(captures) end
    end
end

local nearest = {
    cmake = function()
        -- GoogleTest: TEST(Suite, Name), TEST_F, TEST_P, TYPED_TEST, as registered by gtest_discover_tests.
        local suite, name = above("^%s*[%u_]*TEST[%u_]*%s*%(%s*([%w_]+)%s*,%s*([%w_]+)")
        return suite and ("^" .. suite .. "%." .. name .. "$"):gsub("%%", "\\")
    end,
    cargo = function()
        local scopes = enclosing({ function_item = true, mod_item = true })
        local path = {}
        for i = #scopes, 1, -1 do path[#path + 1] = scopes[i].name end
        return #path > 0 and table.concat(path, "::") or nil
    end,
    dotnet = function()
        local scopes = enclosing({ method_declaration = true, class_declaration = true, record_declaration = true })
        local path = {}
        for i = #scopes, 1, -1 do path[#path + 1] = scopes[i].name end
        return #path > 0 and table.concat(path, ".") or nil
    end,
    npm = function()
        return above("^%s*[%w_.]*%f[%w]it%s*%(%s*[\"'`](.-)[\"'`]")
            or above("^%s*[%w_.]*%f[%w]test%s*%(%s*[\"'`](.-)[\"'`]")
            or above("^%s*[%w_.]*%f[%w]describe%s*%(%s*[\"'`](.-)[\"'`]")
    end,
}

local function npm_test_script(root)
    local ok, package = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(vim.fs.joinpath(root, "package.json")), "\n"))
    end)
    return ok and type(package) == "table" and type(package.scripts) == "table" and package.scripts.test or nil
end

-- Each handler returns a list of commands to run in order, or nil and a message.
local handlers = {
    cmake = function(root, filter)
        local cmake = require("cmake-tools")
        local directory = tostring(cmake.get_build_directory())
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
        return { build, ctest }, nil, cmake.get_build_environment()
    end,
    cargo = function(root, filter)
        local command = { "cargo", "test" }
        local target = targets.selected(root, "cargo")
        if target then vim.list_extend(command, { "--package", target.package }) end
        local profile = targets.cargo_profile(root)
        if profile ~= "dev" then vim.list_extend(command, { "--profile", profile }) end
        vim.list_extend(command, { "--color", "never" })
        if filter then command[#command + 1] = filter end
        return { command }
    end,
    dotnet = function(root, filter, scope)
        local command = { "dotnet", "test" }
        if scope then
            command[#command + 1] = scope
        else
            local target = targets.selected(root, "dotnet")
            if target and target.solution then command[#command + 1] = target.solution end
        end
        if filter then vim.list_extend(command, { "--filter", "FullyQualifiedName~" .. filter }) end
        return { command }
    end,
    npm = function(root, filter)
        local script = npm_test_script(root)
        if not script then return nil, "This npm project needs a test script in package.json" end
        local command = { "npm", "test" }
        if filter then
            local flag = script:find("node %-%-test") and "--test-name-pattern" or "-t"
            vim.list_extend(command, { "--", flag, filter })
        end
        return { command }
    end,
}

-- The project that owns the current file, for .NET solutions with several test projects.
local function dotnet_scope(root)
    local file = vim.api.nvim_buf_get_name(0)
    if file == "" then return end
    local project = vim.fs.find(function(name) return name:match("%.csproj$") end, {
        path = vim.fs.dirname(file), upward = true, stop = vim.fs.dirname(root), type = "file",
    })[1]
    return project and vim.fs.relpath(root, project) or nil
end

---@param kind "all"|"nearest"|"last"
---@param run_task fun(root: string, command: string[], opts: table)
function M.run(kind, root, tool, run_task, warn)
    local request
    if kind == "last" then
        request = last[root]
        if not request then return warn("No tests have run in this project yet") end
    else
        request = { tool = tool }
        if kind == "nearest" then
            request.filter = nearest[tool] and nearest[tool]()
            if not request.filter then return warn("No test found around the cursor") end
            if tool == "dotnet" then request.scope = dotnet_scope(root) end
        end
    end
    local handler = handlers[request.tool]
    if not handler then return warn("This build system has no test handler") end
    local commands, message, env = handler(root, request.filter, request.scope)
    if not commands then return warn(message) end
    last[root] = request

    local function step(index)
        run_task(root, commands[index], {
            operation = index == #commands and "Tests" or "Build",
            env = env,
            on_success = index < #commands and function() step(index + 1) end or nil,
        })
    end
    step(1)
end

return M
