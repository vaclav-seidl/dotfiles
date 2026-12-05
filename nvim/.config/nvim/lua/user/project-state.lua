-- Per-project state kept in stdpath("state") (selections, profiles, artifacts), plus the
-- shared Snacks picker and command capture that project modes use.
local M = {}

local function warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Build and run" })
end

local function state_path(root, key)
    -- The folder keeps its old name so selections saved before the rename still load.
    return vim.fs.joinpath(vim.fn.stdpath("state"), "project-targets", vim.fn.sha256(root .. "\n" .. key))
end

-- The statusline reads selections every refresh, so keep them in memory.
local cache = {}
local NONE = {}

function M.forget()
    cache = {}
end

--- A value saved for the project under key, or nil.
function M.get(root, key)
    local path = state_path(root, key)
    local cached = cache[path]
    if cached ~= nil then
        if cached == NONE then return end
        return vim.deepcopy(cached)
    end
    local ok, value = false, nil
    if vim.fn.filereadable(path) == 1 then
        ok, value = pcall(function()
            return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
        end)
    end
    if not ok then value = nil end
    cache[path] = value == nil and NONE or value
    return vim.deepcopy(value)
end

--- Save a value for the project under key.
function M.set(root, key, value)
    local path = state_path(root, key)
    local staging = path .. "." .. vim.uv.os_getpid()
    local ok, err = pcall(function()
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile({ vim.json.encode(value) }, staging)
        local renamed, message = vim.uv.fs_rename(staging, path)
        if not renamed then error(message, 0) end
    end)
    cache[path] = nil
    if ok then cache[path] = vim.deepcopy(value) end
    if not ok then
        vim.fn.delete(staging)
        warn("Could not save project state: " .. err)
    end
end

function M.pick(title, targets, active, on_choice)
    local items = {}
    local active_index
    for _, target in ipairs(targets) do
        items[#items + 1] = {
            text = target.label,
            target = target,
            active = target.id == active,
        }
        if target.id == active then active_index = #items end
    end
    if #items == 0 then return warn("No targets found") end
    require("snacks").picker.pick({
        title = title,
        items = items,
        layout = { preset = "select" },
        auto_confirm = false,
        sort = { fields = { "score:desc", "idx" } },
        format = function(item)
            return {
                { item.active and "● " or "  ", "DiagnosticOk" },
                { item.text, item.active and "DiagnosticOk" or "Normal" },
            }
        end,
        on_show = function(picker)
            if active_index then
                picker.list:set_target(active_index, 1)
                picker.list:update()
            end
        end,
        confirm = function(picker, item)
            picker:close()
            if item then on_choice(item.target) end
        end,
    })
end

function M.capture(root, command, on_success)
    if vim.fn.executable(command[1]) ~= 1 then return warn(command[1] .. " is unavailable") end
    local ok, err = pcall(vim.system, command, { cwd = root, text = true }, vim.schedule_wrap(function(result)
        if result.code == 0 then
            on_success(result.stdout or "")
        else
            local message = vim.trim(result.stderr or "")
            if message == "" then message = vim.trim(result.stdout or "") end
            warn(table.concat(command, " ") .. " failed" .. (message ~= "" and "\n" .. message or ""))
        end
    end))
    if not ok then warn(tostring(err)) end
end

--- Save the chosen item under key; with auto_select, a single item is chosen without asking.
function M.choose(root, key, title, items, auto_select)
    local selected = M.get(root, key)
    local function save(item) M.set(root, key, item) end
    if auto_select and #items == 1 then
        save(items[1])
        vim.notify("Selected " .. items[1].label)
    else
        M.pick(title, items, selected and selected.id, save)
    end
end

return M
