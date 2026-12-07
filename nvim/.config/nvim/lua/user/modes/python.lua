-- Python: pyproject.toml or requirements projects, run through uv, Poetry, PDM, or pip with
-- a plain .venv. There is no build step, so <leader>cb syncs the environment instead.
local tests = require("user.tests")

local windows = vim.fn.has("win32") == 1
local system_python = windows and "python" or "python3"

local function exists(root, name) return vim.uv.fs_stat(vim.fs.joinpath(root, name)) ~= nil end

local function read(root, name)
    local ok, lines = pcall(vim.fn.readfile, vim.fs.joinpath(root, name))
    return ok and table.concat(lines, "\n") or ""
end

local function tool(root)
    if exists(root, "uv.lock") then return "uv" end
    if exists(root, "poetry.lock") or read(root, "pyproject.toml"):find("%[tool%.poetry%]") then return "Poetry" end
    if exists(root, "pdm.lock") then return "PDM" end
    return "pip"
end

local function executable_in(venv, name)
    return vim.fs.joinpath(venv, windows and "Scripts" or "bin", name .. (windows and ".exe" or ""))
end

-- The project's virtual environment: .venv at the root, or the one Poetry keeps elsewhere.
local venvs = {}
local function venv(root)
    if venvs[root] == nil then
        local found = vim.fs.joinpath(root, ".venv")
        if vim.fn.isdirectory(found) == 0 then
            found = false
            if tool(root) == "Poetry" and vim.fn.executable("poetry") == 1 then
                local result = vim.system({ "poetry", "env", "info", "-p" }, { cwd = root, text = true }):wait(3000)
                local path = result.code == 0 and vim.trim(result.stdout or "") or ""
                if path ~= "" then found = path end
            end
        end
        venvs[root] = found
    end
    return venvs[root] or nil
end

local M = {
    name = "Python",
    markers = { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "Pipfile" },
    language = "Python",
    tool = tool,
    executables = { system_python },
}

--- The environment's interpreter, if the project has one (also used by basedpyright and debugpy).
function M.python(root)
    local found = venv(root)
    local python = found and executable_in(found, "python")
    return python and vim.fn.executable(python) == 1 and python or nil
end

--- basedpyright resolves imports with the project's interpreter (called from its before_init).
function M.lsp_init(_, config)
    local python = config.root_dir and M.python(config.root_dir)
    -- Update in place: the client serves workspace/configuration from this same table.
    if python and config.settings then
        config.settings.python = config.settings.python or {}
        config.settings.python.pythonPath = python
    end
end

function M.forget() venvs = {} end

-- A command in the project's environment: through the tool, or the .venv's own executables.
local function in_env(ctx, command)
    local name = tool(ctx.root)
    if name == "uv" then return vim.list_extend({ "uv", "run" }, command) end
    if name == "Poetry" then return vim.list_extend({ "poetry", "run" }, command) end
    if name == "PDM" then return vim.list_extend({ "pdm", "run" }, command) end
    local found = venv(ctx.root)
    local program = command[1] == "python" and (M.python(ctx.root) or system_python)
        or (found and executable_in(found, command[1]) or command[1])
    return vim.list_extend({ program }, command, 2)
end

-- Targets -----------------------------------------------------------------------

-- Entry points from [project.scripts] or [tool.poetry.scripts]: name = "module:function".
local function entry_points(root)
    local points, section = {}, nil
    for line in vim.gsplit(read(root, "pyproject.toml"), "\n", { plain = true }) do
        local header = line:match("^%s*%[([^%]]+)%]")
        if header then
            section = vim.trim(header)
        elseif section == "project.scripts" or section == "tool.poetry.scripts" then
            local name, value = line:match("^%s*[\"']?([%w_.-]+)[\"']?%s*=%s*[\"']([^\"']+)[\"']")
            if name then
                points[#points + 1] = { id = "script:" .. name, label = name .. "  (" .. value .. ")",
                    kind = "script", name = name, entry = value }
            end
        end
    end
    return points
end

-- main.py at the root, and packages with a __main__.py (at the root or under src/).
local function mains(root)
    local found = {}
    if exists(root, "main.py") then found[#found + 1] = { id = "file:main.py", label = "main.py", kind = "file", path = "main.py" } end
    for _, pattern in ipairs({ "*/__main__.py", "src/*/__main__.py" }) do
        for _, path in ipairs(vim.fn.glob(vim.fs.joinpath(root, pattern), false, true)) do
            local package = vim.fs.basename(vim.fs.dirname(path))
            if not package:match("^%.") then
                found[#found + 1] = { id = "module:" .. package, label = "python -m " .. package, kind = "module", module = package }
            end
        end
    end
    return found
end

local current = { id = "current", label = "Current file", kind = "current" }

local function candidates(root)
    return vim.list_extend(vim.list_extend(entry_points(root), mains(root)), { current })
end

-- The selected target; without one, the only entry point or main module, else the current file.
local function resolve(ctx)
    local target = ctx.target()
    if not target then
        local list = candidates(ctx.root)
        target = #list == 2 and list[1] or current
    end
    if target.kind == "current" then
        local file = vim.api.nvim_buf_get_name(0)
        if not file:match("%.py$") then return nil, "Open a Python file or select a target with <leader>cpt" end
        return vim.tbl_extend("force", target, { path = vim.fs.relpath(ctx.root, file) or file })
    end
    return target
end

function M.select_target(ctx) ctx.choose_target("Python Targets", candidates(ctx.root)) end

function M.status(ctx)
    local target = ctx.target()
    return nil, target and (target.name or target.module or target.path or "current file")
end

-- Actions -----------------------------------------------------------------------

function M.build(ctx, done)
    local name = tool(ctx.root)
    local opts = { operation = "Sync", on_success = done }
    if name == "uv" then return ctx.task({ "uv", "sync" }, opts) end
    if name == "Poetry" then return ctx.task({ "poetry", "install" }, opts) end
    if name == "PDM" then return ctx.task({ "pdm", "install" }, opts) end
    -- pip: create .venv if needed, then install requirements.txt or the project itself.
    local function install()
        local python = executable_in(vim.fs.joinpath(ctx.root, ".venv"), "python")
        local what = exists(ctx.root, "requirements.txt") and { "-r", "requirements.txt" } or { "-e", "." }
        ctx.task(vim.list_extend({ python, "-m", "pip", "install" }, what), opts)
    end
    if venv(ctx.root) then return install() end
    ctx.task({ system_python, "-m", "venv", ".venv" }, {
        operation = "Sync",
        on_success = function()
            venvs[ctx.root] = nil
            install()
        end,
    })
end

function M.run(ctx)
    local target, message = resolve(ctx)
    if not target then return ctx.warn(message) end
    if target.kind == "script" then return ctx.launch({ command = in_env(ctx, { target.name }) }) end
    if target.kind == "module" then return ctx.launch({ command = in_env(ctx, { "python", "-m", target.module }) }) end
    ctx.launch({ command = in_env(ctx, { "python", target.path }) })
end

-- Running needs no build: uv syncs by itself, and <leader>cb syncs the others.
M.build_run = M.run

-- debugpy runs the target with the project's interpreter; entry points call their function.
function M.debug(ctx)
    local target, message = resolve(ctx)
    if not target then return ctx.warn(message) end
    local config = {
        type = "python", request = "launch", name = "Python: " .. (target.name or target.module or target.path),
        cwd = ctx.root, pythonPath = M.python(ctx.root) or system_python, console = "integratedTerminal",
    }
    if target.kind == "script" then
        local module, func = target.entry:match("^%s*([%w_.]+)%s*:%s*([%w_.]+)")
        config.code = ("import sys; from %s import %s as main; sys.exit(main())"):format(module, func)
    elseif target.kind == "module" then
        config.module = target.module
    else
        config.program = vim.fs.joinpath(ctx.root, target.path)
    end
    ctx.debug_config(config)
end

-- Caches and packaging output; never .venv. Runs as a task so the removed paths are listed.
function M.clean(ctx)
    local script = table.concat({
        "import pathlib, shutil",
        "names = {'__pycache__', '.pytest_cache', '.ruff_cache', '.mypy_cache'}",
        "skip = {'.venv', '.git', 'node_modules'}",
        "found = [p for p in pathlib.Path('.').rglob('*') if p.is_dir() and p.name in names",
        "         and not skip.intersection(p.parts)]",
        "found += [p for p in pathlib.Path('.').glob('*') if p.name in ('build', 'dist') or p.name.endswith('.egg-info')]",
        "for p in found:",
        "    print('removed', p); shutil.rmtree(p, ignore_errors=True)",
        "print(len(found), 'folders removed')",
    }, "\n")
    ctx.task({ M.python(ctx.root) or system_python, "-c", script }, { operation = "Clean", name = "Clean Python caches" })
end

M.test = {
    -- pytest node id: path::Class::test_function.
    nearest = function(ctx)
        local file = vim.api.nvim_buf_get_name(0)
        local path = file:match("%.py$") and tests.path({ function_definition = true, class_definition = true }, "::")
        return path and ((vim.fs.relpath(ctx.root, file) or file) .. "::" .. path)
    end,
    commands = function(ctx, filter)
        local command = in_env(ctx, { "python", "-m", "pytest" })
        if filter then command[#command + 1] = filter end
        return { command }
    end,
}

-- Project info: the tool, the environment's Python, and the entry points.
function M.info(ctx)
    local name = tool(ctx.root)
    local lines = {}
    local program = ({ uv = "uv", Poetry = "poetry", PDM = "pdm" })[name]
    if program and vim.fn.executable(program) == 1 then
        local result = vim.system({ program, "--version" }, { text = true }):wait(2000)
        lines[#lines + 1] = "- Tool: " .. vim.trim((result.stdout or ""):gsub("\n.*", ""))
    else
        lines[#lines + 1] = "- Tool: " .. name .. (program and " (not installed)" or "")
    end
    local found = venv(ctx.root)
    local version = found and read(found, "pyvenv.cfg"):match("version[_info]*%s*=%s*([%d.]+)")
    lines[#lines + 1] = "- Environment: " .. (found and (vim.fn.fnamemodify(found, ":~:.") .. (version and (" (Python " .. version .. ")") or ""))
        or "none yet; <leader>cb creates it")
    local points = vim.tbl_map(function(point) return point.name end, entry_points(ctx.root))
    if #points > 0 then lines[#lines + 1] = "- Entry points: " .. table.concat(points, ", ") end
    return lines
end

-- Tooling -----------------------------------------------------------------------

-- Traceback frames; pytest's "file:line: Error" lines match the generic patterns.
M.errorformat = { '%\\s%#File "%f"\\, line %l%.%#' }

M.filetypes = { "python" }
M.parsers = { "python" }
M.mason = { "debugpy" }

M.lsp = {
    basedpyright = {
        mason = "basedpyright",
        config = {
            settings = { python = {} },
            before_init = function(params, config) M.lsp_init(params, config) end,
        },
    },
    -- Linting, formatting (<leader>cf) and fixes.
    ruff = { mason = "ruff" },
}

-- debugpy from Mason runs with its own Python; the program uses the project's interpreter.
function M.dap(tools)
    return {
        adapters = {
            python = {
                type = "executable",
                command = vim.fs.joinpath(tools.mason, "debugpy", "venv", windows and "Scripts/python.exe" or "bin/python"),
                args = { "-m", "debugpy.adapter" },
            },
        },
        configurations = {
            python = { { name = "Launch Python file", type = "python", request = "launch", program = "${file}",
                cwd = "${workspaceFolder}", console = "integratedTerminal",
                pythonPath = function() return M.python(vim.fn.getcwd()) or system_python end } },
        },
    }
end

return M
