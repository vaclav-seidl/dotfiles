-- :checkhealth user.modes — the project at the working directory, then every mode's
-- declared tooling: build tools, Mason packages, language servers, parsers, debug adapters.
local M = {}

local health = vim.health

local function installed(registry, package)
    local ok, result = pcall(registry.is_installed, package)
    return ok and result
end

local function check_project(mode)
    health.start("Project")
    local root = vim.uv.cwd()
    local id = mode.get(root)
    if not id then
        return health.info("No project mode at " .. vim.fn.fnamemodify(root, ":~")
            .. ". Supported: " .. mode.supported())
    end
    local origin = mode.selected(root) and "selected with <leader>cpm" or "detected"
    health.ok(("%s at %s (%s)"):format(mode.badge(root, id), vim.fn.fnamemodify(root, ":~"), origin))
    local others = vim.tbl_filter(function(other) return other ~= id end, mode.detect(root))
    if #others > 0 then
        health.info("Also detected here: " .. table.concat(vim.tbl_map(function(other)
            return mode.modes[other].name
        end, others), ", "))
    end
    local tool = mode.tool(root, id)
    if tool and tool ~= mode.modes[id].name then
        local program = tool:lower()
        if vim.fn.executable(program) == 1 then
            health.ok("Tool " .. tool .. ": " .. vim.fn.exepath(program))
        elseif program ~= "pip" then
            health.warn("Tool " .. tool .. " is not installed", { "Install " .. tool .. " to build and run this project" })
        end
    end
end

local function check_mode(spec, registry)
    health.start(spec.name .. " mode")
    for _, program in ipairs(spec.executables or {}) do
        if vim.fn.executable(program) == 1 then
            health.ok(program .. ": " .. vim.fn.exepath(program))
        else
            health.warn(program .. " not found", { "Install it to build, run and test " .. spec.name .. " projects" })
        end
    end

    local packages = vim.deepcopy(spec.mason or {})
    for name, server in vim.spairs(spec.lsp or {}) do
        local label = "language server " .. name
        if server.mason and registry then
            if installed(registry, server.mason) then
                health.ok(label .. " (" .. server.mason .. ")")
            else
                health.warn(label .. ": " .. server.mason .. " is not installed", { "Run :MasonToolsInstall" })
            end
        end
    end
    for _, package in ipairs(packages) do
        if registry then
            if installed(registry, package) then
                health.ok("Mason package " .. package)
            else
                health.warn("Mason package " .. package .. " is not installed", { "Run :MasonToolsInstall" })
            end
        end
    end

    local missing = vim.tbl_filter(function(parser)
        return not vim.treesitter.language.add(parser)
    end, spec.parsers or {})
    if #missing == 0 then
        if spec.parsers and #spec.parsers > 0 then health.ok("Tree-sitter parsers: " .. table.concat(spec.parsers, ", ")) end
    else
        health.warn("Tree-sitter parsers missing: " .. table.concat(missing, ", "), { "Run :TSInstallLanguages" })
    end

    if spec.dap then
        local tools = {
            mason = vim.fs.joinpath(vim.env.MASON or vim.fs.joinpath(vim.fn.stdpath("data"), "mason"), "packages"),
            program = function() return function() end end,
        }
        local ok, declared = pcall(spec.dap, tools)
        for name, adapter in vim.spairs(ok and declared.adapters or {}) do
            local command = adapter.command or (adapter.executable and adapter.executable.command)
            local found = command and (vim.fn.executable(command) == 1 or vim.uv.fs_stat(command) ~= nil)
            if found then
                health.ok("debug adapter " .. name)
            else
                health.warn("debug adapter " .. name .. ": " .. tostring(command) .. " not found", { "Run :MasonToolsInstall" })
            end
        end
    end
end

function M.check()
    local mode = require("user.project-mode")
    check_project(mode)
    -- Loading Mason puts its packages on PATH and makes the registry available.
    local ok, registry = pcall(function()
        require("lazy").load({ plugins = { "mason.nvim" } })
        return require("mason-registry")
    end)
    if not ok then
        health.start("Mason")
        health.warn("mason.nvim could not be loaded; package checks are skipped")
        registry = nil
    end
    for _, spec in ipairs(mode.all()) do
        check_mode(spec, registry)
    end
end

return M
