-- Builds and program runs are overseer tasks: live output in a terminal buffer, progress
-- in the statusline, and build errors parsed into the quickfix list when a build finishes.
-- A project has one build slot and one run slot, so a running program never blocks a build.
local M = {}
local builds = {}
local runs = {}
-- Set when a build succeeds; the run it starts as a follow-up must not replace it as the
-- thing <leader>c. repeats. Every key action clears it first (M.begin).
local follow_up = {}

function M.warn(message)
    vim.notify(message, vim.log.levels.WARN, { title = "Build and run" })
end

-- The task list docks at the bottom and previews the focused task's output.
function M.log(root)
    local build = builds[root]
    if not build then return M.warn("No build output for this project") end
    require("overseer").open({ enter = true, focus_task_id = build.task.id })
end

-- Open the panel on a task that just started and put the cursor in its output window
-- (normal mode, so q or Esc dismisses it at once; i types into a running program).
local function show_started(task)
    require("overseer").open({ enter = true, focus_task_id = task.id })
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "OverseerOutput" then
            return vim.api.nvim_set_current_win(win)
        end
    end
end

function M.close_log()
    require("overseer").close()
end

-- One quickfix list per project, reused by every run, so successful runs never push
-- empty lists onto the stack. A clean run clears the list without switching to it.
local lists = {}
local function quickfix(root, build, focus)
    local list = lists[root] and vim.fn.getqflist({ id = lists[root], nr = 0 }) or { nr = 0 }
    if list.nr == 0 then
        if #build.items == 0 then return false end
        vim.fn.setqflist({}, " ", { title = build.title, items = build.items })
        lists[root] = vim.fn.getqflist({ id = 0 }).id
        return true
    end
    vim.fn.setqflist({}, "r", { id = lists[root], title = build.title, items = build.items })
    if focus and vim.fn.getqflist({ id = 0 }).id ~= lists[root] then
        vim.cmd.chistory({ count = list.nr, mods = { silent = true } })
    end
    return true
end

function M.errors(root)
    local build = builds[root]
    if not build then return M.warn("No build output for this project") end
    if M.running(root) then return M.warn("The build is still running") end
    -- Nothing to jump to: show the output instead.
    if #build.items == 0 then return M.log(root) end

    quickfix(root, build, true)
    require("snacks").picker.qflist({
        title = "Build errors and warnings",
        confirm = function(picker, item)
            if not item then return end
            picker:close()
            quickfix(root, build, true)
            vim.cmd.cc({ count = item.idx })
        end,
    })
end

-- Error locations: the active project mode's patterns (field errorformat) between the
-- project directory, which resolves relative paths, and generic file:line fallbacks.
local function errorformat(root)
    local mode = require("user.project-mode")
    local id = mode.get(root)
    local patterns = { "%DProject directory: %f" }
    vim.list_extend(patterns, id and mode.modes[id].errorformat or {})
    vim.list_extend(patterns, { "%f:%l:%c:%m", "%f:%l:%m" })
    return table.concat(patterns, ",")
end

function M.running(root)
    local build = builds[root]
    return build ~= nil and build.task:is_running()
end

--- Name and status of the latest build, test or task for this project, or nil.
function M.last(root)
    local build = builds[root]
    if not build then return end
    return { name = build.title, status = build.task.status, errors = #build.items }
end

-- Programs started with Run that are still running, newest first.
local function running_programs(root)
    local list = {}
    for _, task in pairs(runs[root] or {}) do
        if not task:is_disposed() and task:is_running() then list[#list + 1] = task end
    end
    table.sort(list, function(a, b) return a.id > b.id end)
    return list
end

-- The most recently started program, running or not.
local function latest_run(root)
    local newest
    for _, task in pairs(runs[root] or {}) do
        if not task:is_disposed() and (not newest or task.id > newest.id) then newest = task end
    end
    return newest
end

--- Pick what to stop: the running build, test or task, and each running program.
function M.stop(root)
    local items = {}
    if M.running(root) then
        local build = builds[root]
        items[1] = { task = build.task, label = build.operation .. ": " .. build.title }
    end
    for _, task in ipairs(running_programs(root)) do
        items[#items + 1] = { task = task, label = "Run: " .. task.name:gsub("^Run ", "") }
    end
    if #items == 0 then return M.warn("Nothing is running in this project") end
    vim.ui.select(items, {
        prompt = "Stop",
        format_item = function(item) return item.label end,
    }, function(item)
        if item then item.task:stop() end
    end)
end

function M.after_success(root, callback)
    if not M.running(root) then return false end
    builds[root].after_success = callback
    return true
end

-- Progress -------------------------------------------------------------------

local spinner = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local redraw_timer

local function redraw_while_running()
    if redraw_timer then return end
    redraw_timer = vim.uv.new_timer()
    redraw_timer:start(0, 150, vim.schedule_wrap(function()
        local any = false
        for root in pairs(builds) do
            if M.running(root) then any = true end
        end
        local ok, lualine = pcall(require, "lualine")
        if ok then lualine.refresh({ place = { "statusline" } }) else vim.cmd.redrawstatus() end
        if not any and redraw_timer then
            redraw_timer:stop()
            redraw_timer:close()
            redraw_timer = nil
        end
    end))
end

-- Read progress from raw output: Ninja "[412/1380]", Make "[ 30%]", or the latest line.
local function track(build, data)
    local text = table.concat(data, "\n")
    for done, total in text:gmatch("%[(%d+)/(%d+)%]") do
        build.done, build.total = tonumber(done), tonumber(total)
    end
    for percent in text:gmatch("%[%s*(%d+)%%%]") do
        build.percent = tonumber(percent)
    end
    -- Terminal progress sequence (OSC 9;4), sent by e.g. dotnet: state 1 carries a percentage.
    for percent in text:gmatch("\27%]9;4;1;(%d+)") do
        build.percent = tonumber(percent)
    end
end

--- Statusline text for a running build, or nil.
function M.progress(root)
    local build = builds[root]
    if not build or not build.task:is_running() then
        local stats = require("user.process-monitor")
        local names = vim.tbl_map(function(task)
            local program = type(task.cmd) == "table" and task.cmd[1]
            local label = program and vim.fs.basename(program) or (task.name:gsub("^Run ", ""))
            local usage = stats.format(task, { compact = true })
            return usage and (label .. " " .. usage) or label
        end, running_programs(root))
        return #names > 0 and ("▶ " .. table.concat(names, ", ")) or nil
    end
    local frame = spinner[math.floor(vim.uv.now() / 100) % #spinner + 1]
    if build.total and build.total > 0 then
        return string.format("%s %d/%d %d%%", frame, build.done, build.total, math.floor(build.done * 100 / build.total))
    elseif build.percent then
        return string.format("%s %d%%", frame, build.percent)
    elseif build.last then
        local last = build.last
        if vim.fn.strchars(last) > 40 then last = vim.fn.strcharpart(last, 0, 39) .. "…" end
        return frame .. " " .. last
    end
    return frame .. " " .. build.operation
end

-- Tasks ----------------------------------------------------------------------

-- Drop terminal control sequences (overseer only strips colour codes): OSC (titles,
-- progress), CSI (cursor moves and show/hide, erase, as dotnet's live display sends) and
-- other two-character escapes. Keep the text after the last carriage return, because
-- progress lines overwrite themselves.
local function visible(line)
    line = line:gsub("\27%][^\7\27]*\7", ""):gsub("\27%][^\27]*\27\\", "")
    line = line:gsub("\27%[[0-?]*[ -/]*[@-~]", ""):gsub("\27[@-Z\\-_]", "")
    return (line:match("([^\r]*)$") or line)
end

local last = {}

--- Repeat the last build, test, script or task started for this project.
function M.rerun(root)
    if not last[root] then return M.warn("Nothing has run in this project yet") end
    last[root]()
end

--- Run a command as a tracked task (progress, quickfix, output on failure).
function M.start(root, command, opts)
    if M.running(root) then return M.warn("A build is already running for this project") end
    local task = require("overseer").new_task({
        name = opts.name or table.concat(command, " "),
        cmd = opts.spawn or command,
        cwd = root,
        env = opts.env,
        components = { "on_exit_set_status" },
    })
    M.adopt(root, task, opts)
    last[root] = function() M.start(root, command, opts) end
end

--- Track and start an overseer task created elsewhere (e.g. from a template), like a build.
function M.adopt(root, task, opts)
    if M.running(root) then
        task:dispose(true)
        return M.warn("A build is already running for this project")
    end
    local previous = builds[root]
    if previous and previous.task ~= task and not previous.task:is_disposed() then previous.task:dispose(true) end
    local definition = task:serialize()
    -- Rerun the exact command; rebuilding from the template would drop arguments and components.
    definition.from_template = nil
    last[root] = function() M.adopt(root, require("overseer").new_task(definition), opts) end

    local overseer = require("overseer")
    local title = task.name
    local build = { task = task, title = title, lines = {}, items = {}, operation = opts.operation or "Build" }
    builds[root] = build

    task:subscribe("on_output", function(_, data) track(build, data) end)
    task:subscribe("on_output_lines", function(_, lines)
        for _, line in ipairs(lines) do
            line = visible(line)
            build.lines[#build.lines + 1] = line
            if line:match("%S") then build.last = vim.trim(line) end
        end
    end)
    task:subscribe("on_complete", vim.schedule_wrap(function(_, status)
        if builds[root] ~= build then return end
        local code = task.exit_code or (status == overseer.STATUS.SUCCESS and 0 or 1)
        local lines = vim.list_extend({ "Project directory: " .. root }, build.lines)
        -- Keep locations in project files; drop runtime and dependency stack frames.
        build.items = vim.tbl_filter(function(item)
            if item.valid ~= 1 or item.bufnr == 0 then return false end
            local file = vim.api.nvim_buf_get_name(item.bufnr)
            return vim.fn.filereadable(file) == 1 and not file:find("/node_modules/", 1, true)
        end, vim.fn.getqflist({ lines = lines, efm = errorformat(root) }).items)
        quickfix(root, build, #build.items > 0)
        if code ~= 0 and status ~= overseer.STATUS.CANCELED and vim.uv.cwd() == root then
            if #build.items > 0 then vim.cmd.copen() else M.log(root) end
        end
        if code == 0 then follow_up[root] = true end
        if opts.on_exit then opts.on_exit(code) end
        if code == 0 and build.after_success then build.after_success() end
    end))

    -- start() raises on some failures and returns false on others (e.g. jobstart rejecting the command).
    local ok, started = pcall(task.start, task)
    if not ok or started == false then
        if builds[root] == build then builds[root] = nil end
        task:dispose(true)
        M.warn("Could not start " .. title .. (ok and "" or ": " .. tostring(started)))
        if opts.on_exit then opts.on_exit(1) end
        return
    end
    -- Show live output and focus it (scripts; builds open only on failure).
    if opts.show then show_started(task) end
    redraw_while_running()
end

-- Runs -----------------------------------------------------------------------

--- Called at the start of every build, run or test key action.
function M.begin(root)
    follow_up[root] = nil
end

--- Run a program as an overseer task. Each program has its own slot, so a server keeps
--- running while a client starts; running the same program again replaces (and stops) it.
--- The panel opens with the cursor in the output; press i to type, q or Esc to close.
function M.run(root, command, opts)
    opts = opts or {}
    local overseer = require("overseer")
    local program = command[1]
    runs[root] = runs[root] or {}
    local previous = runs[root][program]
    if previous and not previous:is_disposed() then
        if previous:is_running() then vim.notify("Stopped the previous run", vim.log.levels.INFO, { title = "Run" }) end
        previous:dispose(true)
    end
    local name = "Run " .. table.concat(vim.list_extend({ vim.fs.basename(command[1]) }, command, 2), " ")
    local task = overseer.new_task({
        name = name,
        cmd = opts.spawn or command,
        cwd = opts.cwd or root,
        env = opts.env,
        components = { "on_exit_set_status" },
    })
    runs[root][program] = task
    if not follow_up[root] then last[root] = function() M.run(root, command, opts) end end
    follow_up[root] = nil
    task:subscribe("on_complete", vim.schedule_wrap(function(_, status)
        if runs[root][program] ~= task or status == overseer.STATUS.CANCELED then return end
        if task.exit_code == 0 then
            vim.notify(name .. " finished", vim.log.levels.INFO, { title = "Run" })
        else
            -- Crash codes (NTSTATUS, .NET's 0xE0434352) read better in hex, as Windows tools show them.
            local code = task.exit_code
            local shown = type(code) == "number" and (code < 0 or code > 0xFFFF)
                and string.format("0x%08X", code % 2 ^ 32) or tostring(code)
            M.warn(name .. " exited with code " .. shown)
        end
        vim.cmd.redrawstatus()
    end))
    local ok, err = pcall(task.start, task)
    if not ok then return M.warn("Could not start " .. name .. ": " .. tostring(err)) end
    require("user.process-monitor").track(task)
    show_started(task)
    redraw_while_running()
end

function M.run_log(root)
    local run = latest_run(root)
    if not run then return M.warn("No run output for this project") end
    require("overseer").open({ enter = true, focus_task_id = run.id })
end

return M
