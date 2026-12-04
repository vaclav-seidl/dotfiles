-- Statusline segment showing the active build system, configuration, and target.
local targets = require("user.project-targets")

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
    local progress = package.loaded["user.build-output"] and require("user.build-output").progress(root)
    local status = table.concat(parts, " · ")
    status = progress and (status .. "  " .. progress) or status
    -- The statusline treats % as a format code; progress and output lines can contain it.
    return (status:gsub("%%", "%%%%"))
end

-- CMake targets whose sources include the file, as "name (type)".
local function owning_targets(file)
    if file == "" or not package.loaded["cmake-tools"] then return {} end
    local ok, all = pcall(function() return require("cmake-tools").get_config():build_targets_with_sources() end)
    local owners = {}
    if ok and type(all) == "table" and type(all.data) == "table" then
        for _, target in ipairs(all.data.sources or {}) do
            if target.path:lower() == file:lower() then
                owners[#owners + 1] = target.name .. " (" .. target.type:lower() .. ")"
            end
        end
    end
    return owners
end

--- Toggle a notification with the project's build system, selections, paths and latest run.
function M.show()
    local root = vim.uv.cwd()
    local kind = root and tool(root)
    if not kind then
        return vim.notify("Not at a CMake, Cargo, .NET or npm project root", vim.log.levels.WARN, { title = "Project" })
    end
    local configuration, target = details(root, kind)
    local lines = {
        "**" .. names[kind] .. "** " .. vim.fn.fnamemodify(root, ":~"),
        "- Configuration: " .. (configuration or "not selected"),
        "- Target: " .. (target or "not selected"),
    }
    if kind == "cmake" and package.loaded["cmake-tools"] then
        local cmake = require("cmake-tools")
        lines[#lines + 1] = "- Build directory: " .. vim.fn.fnamemodify(tostring(cmake.get_build_directory()), ":~:.")
        local ok, path = pcall(cmake.get_launch_target_path)
        if ok and type(path) == "string" then lines[#lines + 1] = "- Executable: " .. vim.fn.fnamemodify(path, ":~:.") end
        local owners = owning_targets(vim.api.nvim_buf_get_name(0))
        if #owners > 0 then lines[#lines + 1] = "- This file is in: " .. table.concat(owners, ", ") end
    end
    local last = package.loaded["user.build-output"] and require("user.build-output").last(root)
    if last then
        local errors = last.errors > 0 and (", " .. last.errors .. " error locations") or ""
        local name = last.name:gsub(vim.pesc(root), ".")
        lines[#lines + 1] = "- Last run: " .. name .. " — " .. last.status:lower() .. errors
    end
    require("user.sticky-notify").toggle("project-info", table.concat(lines, "\n"), vim.log.levels.INFO, "Project")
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
