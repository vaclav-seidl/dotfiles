-- One task picker: the project's scripts/ folder plus everything overseer detects
-- (npm scripts, Makefile and justfile targets, VS Code tasks.json, cargo, ...).
-- Tasks run like builds: progress in the statusline, errors in quickfix.
local output = require("user.build-output")

local M = {}
local last_arguments = {}

local windows = vim.fn.has("win32") == 1

-- Prefer PowerShell 7: Windows PowerShell 5.1 leaves $PSScriptRoot empty in param() defaults.
local function powershell()
    if vim.fn.executable("pwsh") == 1 then return "pwsh" end
    if not windows then return end
    -- A Store install puts pwsh on PATH as an app execution alias (a reparse point), which
    -- executable() and so jobstart() reject; use the versioned exe the alias points to.
    local alias = vim.fs.joinpath(vim.env.LOCALAPPDATA or "", "Microsoft", "WindowsApps", "pwsh.exe")
    local target = vim.uv.fs_readlink(alias)
    if target and vim.fn.executable(target) == 1 then return target end
    return "powershell"
end

-- Interpreter command for a script on this platform, or nil when it cannot run here.
local function interpreter(path)
    local extension = vim.fn.fnamemodify(path, ":e"):lower()
    if extension == "py" then
        return { windows and "python" or "python3", path }
    elseif extension == "ps1" then
        local shell = powershell()
        return shell and { shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path }
    elseif windows then
        if extension == "cmd" or extension == "bat" then return { "cmd", "/c", path } end
    elseif extension == "sh" then
        return { "bash", path }
    elseif extension == "" and vim.fn.executable(path) == 1 then
        return { path }
    end
end

-- Overseer template provider: one template per runnable top-level file in scripts/.
M.provider = {
    name = "project scripts",
    generator = function(search)
        local root = search.dir
        local directory = vim.fs.joinpath(root, "scripts")
        if vim.fn.isdirectory(directory) == 0 then return "No scripts/ folder" end
        local templates = {}
        for name, kind in vim.fs.dir(directory) do
            local path = vim.fs.joinpath(directory, name)
            local command = (kind == "file" or kind == "link") and vim.fn.isdirectory(path) == 0 and interpreter(path)
            if command then
                templates[#templates + 1] = {
                    name = "script " .. name,
                    desc = "scripts/" .. name,
                    builder = function()
                        return { name = "script " .. name, cmd = command, cwd = root, metadata = { script = path } }
                    end,
                }
            end
        end
        return templates
    end,
}

-- Split arguments on whitespace, keeping single- or double-quoted groups together.
local function split(text)
    local arguments, current, quote = {}, nil, nil
    for char in text:gmatch(".") do
        if quote then
            if char == quote then quote = nil else current = current .. char end
        elseif char == '"' or char == "'" then
            quote, current = char, current or ""
        elseif char:match("%s") then
            if current then arguments[#arguments + 1], current = current, nil end
        else
            current = (current or "") .. char
        end
    end
    if current then arguments[#arguments + 1] = current end
    return arguments
end

local function start(root, task)
    local name = task.name
    output.adopt(root, task, {
        operation = name,
        show = true,
        on_exit = function(code)
            if code == 0 then
                vim.notify(name .. " finished", vim.log.levels.INFO, { title = "Tasks" })
            else
                vim.notify(name .. " failed (exit " .. code .. ")", vim.log.levels.ERROR, { title = "Tasks" })
            end
        end,
    })
end

function M.pick()
    local root = vim.uv.cwd()
    if output.running(root) then return output.warn("A build or task is already running for this project") end
    require("overseer").run_task({
        autostart = false,
        cwd = root,
        search_params = { dir = root },
        -- Our tracking handles status, notifications and quickfix; drop the template defaults.
        on_build = function(definition) definition.components = { "on_exit_set_status" } end,
    }, function(task, err)
        if not task then
            if err then output.warn(err) end
            return
        end
        local script = task.metadata.script
        if not script then return start(root, task) end
        -- The picker leaves insert mode after this callback; open the prompt afterwards.
        vim.schedule(function()
            Snacks.input({ prompt = "Arguments for " .. vim.fs.basename(script), default = last_arguments[script] or "" },
                function(value)
                    if value == nil then return task:dispose(true) end -- cancelled
                    last_arguments[script] = value
                    vim.list_extend(task.cmd, split(value))
                    if value ~= "" then task.name = task.name .. " " .. value end
                    start(root, task)
                end)
        end)
    end)
end

return M
