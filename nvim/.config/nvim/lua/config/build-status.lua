-- Statusline segment showing the active build system, configuration, and target.
local targets = require("config.project-targets")

local M = {}
local tools = {}
local cmake_sessions = {}

local names = { cmake = "CMake", cargo = "Cargo", dotnet = ".NET", npm = "npm" }

local function tool(root)
    if tools[root] == nil then tools[root] = targets.tool(root) or false end
    return tools[root] or nil
end

-- Read cmake-tools' saved session without loading the plugin.
local function cmake_session(root)
    if cmake_sessions[root] == nil then
        local name = root:gsub("[/\\:]", "") .. ".lua"
        local path = vim.fs.joinpath(vim.fn.stdpath("data"), "cmake_tools_nvim", name)
        local ok, saved = pcall(dofile, path)
        cmake_sessions[root] = ok and type(saved) == "table" and saved or {}
    end
    return cmake_sessions[root]
end

local function cmake(root)
    local state = cmake_session(root)
    if package.loaded["cmake-tools"] then
        local plugin = require("cmake-tools")
        state = {
            build_preset = plugin.get_build_preset(),
            configure_preset = plugin.get_configure_preset(),
            build_type = plugin.get_build_type(),
            build_target = plugin.get_build_target(),
            launch_target = plugin.get_launch_target(),
        }
    end
    local configuration = state.build_preset or state.configure_preset or state.build_type
    local selected = type(state.build_target) == "table" and #state.build_target == 1 and state.build_target[1]
    return configuration, selected or state.launch_target
end

local function details(root, kind)
    if kind == "cmake" then return cmake(root) end
    local target = targets.selected(root, kind)
    if kind == "cargo" then
        local name = target and (target.package == target.name and target.name
            or target.package .. "/" .. target.name)
        return targets.cargo_profile(root), name
    elseif kind == "dotnet" then
        return nil, target and vim.fn.fnamemodify(target.id, ":t:r")
    end
end

function M.status()
    local root = vim.uv.cwd()
    local kind = root and tool(root)
    if not kind then return "" end
    local parts = { names[kind] }
    local configuration, target = details(root, kind)
    if configuration and configuration ~= "" then parts[#parts + 1] = configuration end
    if target and target ~= "" then parts[#parts + 1] = target end
    return table.concat(parts, " · ")
end

function M.forget()
    tools, cmake_sessions = {}, {}
    targets.forget()
end

vim.api.nvim_create_autocmd({ "DirChanged", "FocusGained" }, {
    group = vim.api.nvim_create_augroup("BuildStatus", { clear = true }),
    callback = M.forget,
})

return M
