-- Run tests through the project mode's test handler. Output goes to the shared build log
-- (<leader>co) and failure locations to the quickfix list (<leader>ce).
local M = {}
local last = {}

-- Helpers for a mode's test.nearest --------------------------------------------

--- Enclosing Tree-sitter nodes of the given types around the cursor, innermost first,
--- as { type, name }, where name is the node's "name" field.
function M.enclosing(types)
    -- Parsing is asynchronous, so a freshly opened buffer may not have a tree yet.
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if parser then parser:parse() end
    local ok, node = pcall(vim.treesitter.get_node, { ignore_injections = false })
    local found = {}
    while ok and node do
        if types[node:type()] then
            local name = node:field("name")[1]
            if name then found[#found + 1] = { type = node:type(), name = vim.treesitter.get_node_text(name, 0) } end
        end
        node = node:parent()
    end
    return found
end

--- The enclosing names from outermost to innermost, joined with sep, or nil.
function M.path(types, sep)
    local scopes = M.enclosing(types)
    local path = {}
    for i = #scopes, 1, -1 do path[#path + 1] = scopes[i].name end
    return #path > 0 and table.concat(path, sep) or nil
end

--- The captures of the first line at or above the cursor that matches a Lua pattern.
function M.above(pattern)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    for lnum = row, 1, -1 do
        local captures = { vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, true)[1]:match(pattern) }
        if #captures > 0 then return unpack(captures) end
    end
end

-- Running ----------------------------------------------------------------------

---@param kind "all"|"nearest"|"last"
function M.run(kind, ctx)
    local modes = require("user.project-mode").modes
    local request
    if kind == "last" then
        request = last[ctx.root]
        if not request then return ctx.warn("No tests have run in this project yet") end
    else
        request = { mode = ctx.mode }
        if kind == "nearest" then
            local test = modes[ctx.mode].test
            if test and test.nearest then request.filter, request.scope = test.nearest(ctx) end
            if not request.filter then return ctx.warn("No test found around the cursor") end
        end
    end
    local test = modes[request.mode].test
    if not test then return ctx.warn("This build system has no test handler") end
    local commands, message, env = test.commands(ctx, request.filter, request.scope)
    if not commands then return ctx.warn(message) end
    last[ctx.root] = request

    local function step(index)
        ctx.task(commands[index], {
            operation = index == #commands and "Tests" or "Build",
            env = env,
            on_success = index < #commands and function() step(index + 1) end or nil,
        })
    end
    step(1)
end

return M
