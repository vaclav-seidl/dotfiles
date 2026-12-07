-- Node: package.json scripts, run through the project's package manager.
local tests = require("user.tests")

local function read_json(path)
    local ok, value = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")) end)
    return ok and type(value) == "table" and value or nil
end

local function scripts(root)
    local manifest = read_json(vim.fs.joinpath(root, "package.json"))
    return manifest and type(manifest.scripts) == "table" and manifest.scripts or {}
end

local managers = { npm = true, pnpm = true, yarn = true, bun = true }
local lockfiles = {
    { "bun.lock", "bun" }, { "bun.lockb", "bun" }, { "pnpm-lock.yaml", "pnpm" },
    { "yarn.lock", "yarn" }, { "package-lock.json", "npm" },
}

-- The packageManager field (Corepack) wins over lockfiles; npm is the fallback.
local function package_manager(root)
    local manifest = read_json(vim.fs.joinpath(root, "package.json"))
    local declared = manifest and type(manifest.packageManager) == "string" and manifest.packageManager:match("^(%a+)@")
    if declared and managers[declared] then return declared end
    for _, entry in ipairs(lockfiles) do
        if vim.uv.fs_stat(vim.fs.joinpath(root, entry[1])) then return entry[2] end
    end
    return "npm"
end

-- A script through the package manager; npm alone needs "--" before the script's arguments.
local function script(ctx, name, args)
    local manager = require("user.project-mode").tool(ctx.root)
    local command = { manager, "run", name }
    if args and #args > 0 then
        if manager == "npm" then command[#command + 1] = "--" end
        vim.list_extend(command, args)
    end
    return command
end

local typescript_hints = {
    inlayHints = {
        parameterNames = { enabled = "literals" },
        parameterTypes = { enabled = true },
        variableTypes = { enabled = true },
        propertyDeclarationTypes = { enabled = true },
        functionLikeReturnTypes = { enabled = true },
        enumMemberValues = { enabled = true },
    },
}

return {
    name = "Node",
    markers = { "package.json" },
    executables = { "node" },
    language = function(root) return vim.uv.fs_stat(vim.fs.joinpath(root, "tsconfig.json")) and "TS" or "JS" end,
    tool = package_manager,

    build = function(ctx, done) ctx.task(script(ctx, "build"), { on_success = done }) end,

    run = function(ctx)
        local manager = require("user.project-mode").tool(ctx.root)
        if vim.fn.executable(manager) ~= 1 then return ctx.warn(manager .. " is unavailable") end
        ctx.launch({ command = script(ctx, "start") })
    end,

    -- No build first: the debugger starts directly (Node and browser configurations).
    debug = function(ctx) ctx.debug() end,

    clean = function(ctx)
        if type(scripts(ctx.root).clean) ~= "string" then
            return ctx.warn("This Node project needs a clean script in package.json")
        end
        ctx.task(script(ctx, "clean"), { operation = "Clean" })
    end,

    test = {
        nearest = function()
            return tests.above("^%s*[%w_.]*%f[%w]it%s*%(%s*[\"'`](.-)[\"'`]")
                or tests.above("^%s*[%w_.]*%f[%w]test%s*%(%s*[\"'`](.-)[\"'`]")
                or tests.above("^%s*[%w_.]*%f[%w]describe%s*%(%s*[\"'`](.-)[\"'`]")
        end,
        commands = function(ctx, filter)
            local test = scripts(ctx.root).test
            if type(test) ~= "string" then return nil, "This Node project needs a test script in package.json" end
            local flag = test:find("node %-%-test") and "--test-name-pattern" or "-t"
            return { script(ctx, "test", filter and { flag, filter } or nil) }
        end,
    },

    -- Tooling -------------------------------------------------------------------

    -- TypeScript compiler errors and JavaScript stack frames.
    errorformat = {
        "%E%f:%l:%c - error %m",
        "%\\s%#at %.%#(%f:%l:%c)",
        "%\\s%#at %f:%l:%c",
    },

    filetypes = { "typescript", "typescriptreact", "javascript", "javascriptreact", "html", "htmlangular", "css" },
    parsers = { "typescript", "tsx", "javascript", "html", "css", "angular" },
    mason = { "js-debug-adapter" },

    lsp = {
        vtsls = { mason = "vtsls", config = { settings = { typescript = typescript_hints, javascript = typescript_hints } } },
        eslint = { mason = "eslint-lsp" },
        -- Angular: completion, navigation and diagnostics in component templates too.
        angularls = { mason = "angular-language-server" },
    },

    -- js-debug for Node and Chrome.
    dap = function(tools)
        local js = {
            type = "server", host = "127.0.0.1", port = "${port}",
            executable = {
                command = "node",
                args = { vim.fs.joinpath(tools.mason, "js-debug-adapter", "js-debug", "src", "dapDebugServer.js"),
                    "${port}", "127.0.0.1" },
            },
        }
        local configurations = {
            { name = "Launch current file in Node", type = "pwa-node", request = "launch",
                program = "${file}", cwd = "${workspaceFolder}", sourceMaps = true },
            { name = "Launch Chrome", type = "pwa-chrome", request = "launch",
                url = function() return vim.fn.input("Application URL: ", "http://localhost:4200") end,
                webRoot = "${workspaceFolder}" },
        }
        return {
            adapters = { ["pwa-node"] = js, ["pwa-chrome"] = js, node = js, chrome = js },
            configurations = {
                javascript = configurations, javascriptreact = configurations,
                typescript = configurations, typescriptreact = configurations,
            },
        }
    end,
}
