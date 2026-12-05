-- Statusline sections for the selected configuration, target and run progress, and the
-- project info notification (<leader>cpi). Both ask the project mode for the details.
local mode = require("user.project-mode")

local M = {}

-- The statusline treats % as a format code; names, progress and output lines can contain it.
local function escape(text)
    return text and text ~= "" and (text:gsub("%%", "%%%%")) or ""
end

local function details(root)
    local id = root and mode.get(root)
    local spec = id and mode.modes[id]
    if not spec or not spec.status then return end
    return spec.status(mode.context(root))
end

--- Lualine components, each its own section: configuration, target, and progress while a run is active.
function M.configuration() return escape((details(vim.uv.cwd()))) end

function M.target() return escape(select(2, details(vim.uv.cwd()))) end

function M.progress()
    local root = vim.uv.cwd()
    return root and package.loaded["user.build-output"] and escape(require("user.build-output").progress(root)) or ""
end

--- Toggle a notification with the project's mode, selections, mode-specific details and latest run.
function M.show()
    local root = vim.uv.cwd()
    local kind = root and mode.get(root)
    if not kind then
        return vim.notify("Not at a " .. mode.supported() .. " project root", vim.log.levels.WARN, { title = "Project" })
    end
    local spec, ctx = mode.modes[kind], mode.context(root)
    local configuration, target = details(root)
    local origin = mode.selected(root) and "selected with <leader>cpm" or "detected"
    local lines = {
        "**" .. mode.badge(root, kind) .. "** " .. vim.fn.fnamemodify(root, ":~"),
        "- Mode: " .. spec.name .. " (" .. origin .. ")",
        "- Configuration: " .. (configuration or "not selected"),
        "- Target: " .. (target or "not selected"),
    }
    if spec.info then
        local ok, extra = pcall(spec.info, ctx)
        vim.list_extend(lines, ok and extra or { "- Details unavailable: " .. tostring(extra) })
    end
    local last = package.loaded["user.build-output"] and require("user.build-output").last(root)
    if last then
        local errors = last.errors > 0 and (", " .. last.errors .. " error locations") or ""
        local name = last.name:gsub(vim.pesc(root), ".")
        lines[#lines + 1] = "- Last run: " .. name .. " — " .. last.status:lower() .. errors
    end
    require("user.sticky-notify").toggle("project-info", table.concat(lines, "\n"), vim.log.levels.INFO, "Project")
end

return M
